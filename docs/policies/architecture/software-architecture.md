# 소프트웨어 아키텍처

> iOS 앱의 기술 아키텍처, 데이터 접근 패턴, 인프라 제약사항.
> 데이터 모델은 현재 소스·테스트와 [`현행 데이터 계약`](../domain/data-model-decisions.integration-test-v2.md), [`Firestore 구현 참조`](../domain/firestore-data-model-contract.md)를 함께 확인한다. [`data-model-decisions.md`](../../data-model-decisions.md)는 호환용 원본 결정 로그이며 현행 계약보다 우선하지 않는다. [`parentodo-master-document.md`](../../archive/data-model/legacy/parentodo-master-document.md)는 역사 기록이다.
> 2026-11-02에는 문서 권위 표현만 정정했다. 나머지 아키텍처 전체를 실행 검증한 것은 아니다. [이전 원문](../../archive/superseded/2026-11-02/policies/architecture/software-architecture.md)을 보존한다.

## Firestore 접근 패턴

### Named Database

Parentodo는 `(default)` 데이터베이스를 사용하지 않음. 반드시 named database 지정:

| 환경 | Database ID | Bundle ID |
|------|-------------|-----------|
| Debug | `parentodo-dev` | `com.2pac.parentodo.dev` |
| Release | `parentodo-prod` | `com.2pac.parentodo.prod` |

앱 코드에서 접근: `UserRepository.databaseName`으로 bundle ID에 따라 Debug(`com.2pac.parentodo.dev`)는 `parentodo-dev`, Release(`com.2pac.parentodo.prod`)는 `parentodo-prod`를 선택한 뒤 `Firestore.firestore(database:)`에 전달한다. 에뮬레이터 실행(`--useEmulators`) 시에는 named DB가 아니라 `(default)` / `Firestore.firestore()` 경로를 사용한다.

### 컴포짓 인덱스 (Collection Group / Collection)

`collectionGroup()` 쿼리에서 여러 필드 조건이나 필터·정렬 조합을 사용하면 **컴포짓 인덱스가 필요**하다. 단일 필드 조건 또는 단일 필드 정렬은 Firestore 자동 단일 필드 인덱스로 처리되므로 컴포짓 인덱스가 필요하지 않다.

현재 필요한 인덱스 (`firestore.indexes.json`):

| 쿼리 범위·컬렉션 | 필드 | 용도 |
|-----------------|------|------|
| `invites` (collection group) | `token` ASC + `used` ASC | 통합/레거시 초대 상태 조회 |
| `invites` (collection group) | `short_code` ASC + `used` ASC | 통합/레거시 6자리 코드 상태 조회 |
| `todos` | `status` ASC + `window_end` ASC | overdue/pending Todo 조회 |
| `todos` | `guide_id` ASC + `subscription_id` ASC + `window_start` ASC | Guide lifecycle 및 subscription 범위 Todo 조회 |
| `guideSubscriptions` (collection group) | `guide_document_id` ASC + `unsubscribed_at` ASC | Guide 구독 상태 조회 |
| `guideSubscriptions` (collection group) | `guide_id` ASC + `guide_version` ASC | 전체 Family 대상 critical Guide 업데이트 |
| `guideSubscriptions` (family collection) | `guide_id` ASC + `guide_version` ASC | 특정 Family로 범위를 제한한 critical Guide 업데이트 |
| `operations` (collection group) | `state` ASC + `updated_at` ASC | terminal operation 정리 |
| `lifecycleOperations` (collection group) | `type` ASC + `state` ASC + `next_retry_at` ASC | anchor 재계산 재시도 탐색 |
| `lifecycleOperations` (collection group) | `type` ASC + `state` ASC + `sealed` ASC + `updated_at` ASC | anchor 재계산 terminal 정리 |
| `lifecycleMarkers` (collection group) | `operation_id` ASC + `status` ASC | anchor 재계산 완료 marker 조회/정리 |

배포:
```bash
# firebase.json의 named DB 타깃(parentodo-dev/parentodo-prod)을 사용한다.
# firestore:rules는 default DB만 배포하므로 사용하지 않는다.
firebase deploy --only firestore:parentodo-dev --project parentodo-4e4c6
```

### FieldPath.documentID() 제약

`collectionGroup` 쿼리에서 `FieldPath.documentID()`를 사용하면 **전체 경로**가 필요 (예: `family/abc/invites/xyz`). bare document ID만 넘기면 `FIRInvalidArgumentException` (odd segments) 크래시. 해결: document ID를 일반 필드(`token`)로 저장 후 해당 필드로 쿼리.

## Firebase 초기화

### GoogleService-Info.plist 복사

파일이 `.gitignore`에 포함되어 있어 fresh clone에는 없음. 빌드 전 반드시 복사 필요:

- **Fastlane**: 각 lane에서 `xcodegen generate` 전에 `cp` 실행
- **로컬 빌드**: pre-build script가 `$CONFIGURATION` 기반으로 복사
  - Debug → `GoogleService-Info-dev.plist`
  - Release → `GoogleService-Info-prod.plist`

파일이 없으면 `FirebaseApp.configure()`에서 `NSException` 크래시 (Swift `do-catch`로 잡히지 않음).

### 이중 초기화 방어

SwiftUI는 `App` struct의 `init()`을 여러 번 호출할 수 있음 (scene reconstruction). `FirebaseApp.configure()`를 두 번 호출하면 `NSException` 크래시. 방어:

```swift
if FirebaseApp.app() == nil {
    FirebaseApp.configure()
}
```

## 인증 (Apple Sign-In)

### Nonce 저장 위치

Apple Sign-In nonce를 `@State`에 저장하면 안 됨. `onRequest` 콜백에서 `@State` 변경 → SwiftUI re-render → `SignInWithAppleButton` 재생성 → `onCompletion` 콜백 연결 해제. 특히 로그아웃 후 재로그인 시 발생.

해결: `AuthRepository.currentNonce`에 저장 (SwiftUI 관찰 대상 아님).

## 초대 플로우 타이밍

현재 초대 토큰 전달은 Universal Link / 커스텀 URL과 6자리 코드 fallback만 사용한다. `UIPasteboard`/클립보드 기반 deferred deep link는 App Store Required Reasons API 리스크 때문에 금지되어 있으며, `ForbiddenAPIsTests.noPasteboardReferencesInSources`가 `Sources/` 내 재도입을 차단한다.

주의:

1. `ParentodoApp`은 `onOpenURL`에서 이메일 매직 링크를 먼저 처리하고, Google OAuth 콜백을 전달한 뒤, `/dev/invite/{token}` 또는 `/invite/{token}` 경로에서 `appState.pendingInviteToken`을 설정한다.
2. Universal Link(`onContinueUserActivity`)도 동일하게 매직 링크 우선 처리 후 초대 토큰을 추출한다.
3. `RootView.resolveInviteIfNeeded()`는 `pendingInviteToken`이 있을 때 `FamilyRepository.lookupInvite(token:)`를 호출하고, 내부적으로 인증된 `lookupFamilyInvite` callable을 사용한다. 조회 성공/미존재 시 pending token을 비우고, 네트워크 등 오류 시에는 로그인 이후 재시도할 수 있도록 pending token을 유지한다.
4. `resolvedInvite`가 설정되면 `OnboardingFlowView`에 전달되고, 초대 수락은 `acceptJoinFamily` callable 경로를 사용한다.

### App Check

프로덕션 `lookupFamilyInvite` callable은 App Check를 강제한다. iOS 앱은 `ParentodoApp` 초기화 시 `DeviceCheckProviderFactory`를 등록하고 조회 요청에 App Check 토큰을 전달한다. 에뮬레이터에서는 callable의 App Check 강제가 비활성화된다.

상세 플로우: [`family-invite-flow.md`](../domain/family-invite-flow.md)

## Related
- [[research/domain/firestore-region-strategy]]
- [[archive/data-model/legacy/parentodo-master-document]]
- [[policies/product/user-state-diagram]]
