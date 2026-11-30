# 앱 안 계정 삭제 리서치

<!-- cites-at: e4752bcd537bb6360b6d17ca8b127ce7fee74f2d -->

작성일 2026-11-25. 기준 커밋은 `fix/server-pinned-chain-105` 89d467d4다. 이 문서는 리서치이며 동작 계약이 아니다. 전제는 iPhone 전용, 미국 시장 출시다. 새 컬렉션·필드·callable 이름은 모두 **제안**이며 코드·Rules에는 아직 없다.

## 요약

Parentodo는 계정을 만들 수 있지만 앱 안에서 계정을 지울 수 없다. App Review Guideline 5.1.1(v)는 계정 생성을 지원하는 앱에 앱 안 계정 삭제를 요구한다. 그래서 지금 상태로는 심사 거절 위험이 있다.

지금 있는 탈퇴 비슷한 기능은 설정의 "가족 나가기" 하나다. 이 기능은 데이터를 남긴다. `users/{uid}`, 부모 Member 문서의 이름과 uid, 가족 문서의 uid 배열, 초대 기록이 그대로 남는다.

제안은 서버 callable 하나(`deleteAccount`, 제안)다. 이 callable은 운영 DB 두 개(`parentodo-dev`, `parentodo-prod`)를 모두 정리하고, Auth 사용자를 마지막에 지운다. 재시도해도 같은 결과가 되도록 만든다. Sign in with Apple 사용자는 삭제 직전에 Apple로 다시 로그인하고, 앱이 받은 authorization code로 Apple 토큰을 폐기한다.

## 1. 외부 요구사항 (1차 출처)

### 1.1 App Review Guideline 5.1.1(v)

> If your app supports account creation, you must also offer account deletion within the app.

출처: https://developer.apple.com/app-store/review/guidelines/ (5.1.1(v) Account Sign-In)

### 1.2 Apple 계정 삭제 안내 페이지

출처: https://developer.apple.com/support/offering-account-deletion-in-your-app/

- 삭제는 "계정을 개발자 기록에서 지우고, 법적으로 보관할 의무가 없는 연관 데이터도 함께 지우는 것"이다.
- 삭제 버튼은 찾기 쉬워야 한다. 보통 앱의 계정 설정에 둔다.
- 일시 비활성화만 제공하면 부족하다.
- 시간이 걸리는 삭제는 허용한다. 걸리는 시간을 알리고, 끝나면 확인을 준다.
- 법 때문에 남기는 정보가 있으면 무엇을 남기고 무엇을 지우는지 알린다.
- 재인증과 확인 단계는 허용한다. 일부러 어렵게 만들면 심사를 통과하지 못한다.
- 전화, 이메일, 상담 채팅 같은 고객지원 절차를 요구하면 안 된다(규제 산업 예외 제외).
- 다른 사람과 공유한 사용자 생성 콘텐츠도 지워야 한다. 사진, 동영상, 글, 리뷰가 예시다. 법 때문에 남겨야 하면 알린다.
- GDPR·CCPA 지역에만 제공하면 부족하다. 모든 사용자가 지울 수 있어야 한다.
- 자동 생성 계정(게스트 계정)도 삭제 대상이다.
- Sign in with Apple 앱은 REST API로 사용자 토큰을 폐기해야 한다. 서버 간 알림 엔드포인트로 Apple 계정 변경을 처리해야 한다.
- 한국에 기반을 둔 개발자는 새 Services ID를 등록할 때 서버 간 알림 엔드포인트를 제공해야 한다.
- 자동 갱신 구독이 있으면 결제 안내가 필요하다. Parentodo에는 인앱 결제가 없으므로 해당 없다(근거는 3.5절).

### 1.3 Sign in with Apple 토큰 폐기

출처: https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens.md

- `POST https://appleid.apple.com/auth/revoke`에 `client_id`, `client_secret`, `token`, `token_type_hint`를 보낸다.
- 폐기하려면 유효한 refresh token이나 access token이 필요하다. 없으면 authorization code를 검증해서 토큰을 만든다.
- 이미 폐기된 토큰도 200을 돌려준다. 그래서 재시도해도 안전하다.

Firebase는 이 과정을 감싼 클라이언트 API를 준다.

출처: https://firebase.google.com/docs/auth/ios/apple (Token revocation 절)

- Firebase는 Sign in with Apple 사용자의 토큰을 저장하지 않는다. 그래서 삭제 전에 사용자가 Apple로 다시 로그인해야 한다.
- 새 `ASAuthorizationAppleIDCredential`의 `authorizationCode`로 `Auth.auth().revokeToken(withAuthorizationCode:)`를 호출한다.
- 선행 조건으로 Firebase 콘솔 Apple 제공자 설정의 "Services ID and OAuth code flow configuration"을 채워야 한다.

### 1.4 Firebase Auth 사용자 삭제

- 클라이언트 `user.delete()`는 최근 로그인이 필요하다. 오래됐으면 `FIRAuthErrorCodeCredentialTooOld`로 실패하고, `reauthenticate(with:)`로 다시 인증해야 한다. 출처: https://firebase.google.com/docs/auth/ios/manage-users
- Admin SDK `getAuth().deleteUser(uid)`는 uid로 지운다. 최근 로그인 조건이 없다. 출처: https://firebase.google.com/docs/auth/admin/manage-users
- Firebase Auth는 고객이 사용자 삭제를 시작한 뒤 180일 안에 운영·백업 시스템에서 인증 정보를 지운다. 출처: https://firebase.google.com/support/privacy

### 1.5 Firestore 사용자 데이터 삭제 방식

- Auth 사용자 삭제 이벤트 트리거가 있다. 현재 문서는 `firebase-functions/identity`의 `onUserDeleted`를 보여준다. 출처: https://firebase.google.com/docs/functions/auth-events
  - 고정 버전 `firebase-functions` 6.6.0(`functions/package-lock.json`)의 v2 `identity.d.ts`에는 `onUserDeleted`가 없다. `beforeUserCreated`, `beforeUserSignedIn`, `beforeEmailSent`, `beforeSmsSent`만 있다(https://unpkg.com/firebase-functions@6.6.0/lib/v2/providers/identity.d.ts). v1 `auth.user().onDelete`는 있다(https://unpkg.com/firebase-functions@6.6.0/lib/v1/providers/auth.d.ts, 52행). 트리거를 쓰려면 v1 함수를 하나 섞거나 패키지를 올려야 한다.
- 공식 확장 "Delete User Data"는 Auth 사용자 삭제 시 uid로 키를 건 경로를 지운다. Firestore, Realtime Database, Cloud Storage만 다룬다. 출처: https://firebase.google.com/docs/extensions/official/delete-user-data
  - Parentodo 데이터는 uid 경로가 아니라 가족 경로에 있고, 가족 공유 판단이 필요하다. 그래서 이 확장으로는 부족하다.

### 1.6 Crashlytics와 Analytics

- Crashlytics는 crash trace와 식별자를 90일 보관한 뒤 삭제를 시작한다. 출처: https://firebase.google.com/support/privacy
- Google Analytics는 Admin API `properties.submitUserDeletion`으로 `userId`, `clientId`, `appInstanceId` 중 하나를 지정해 사용자 삭제를 요청한다. 출처: https://developers.google.com/analytics/devguides/config/admin/v1/rest/v1alpha/properties/submitUserDeletion

## 2. 지금 앱의 로그인 방식

`parentodo-ios/Parentodo/Sources/Repositories/AuthRepository.swift`가 네 가지를 쓴다.

- Apple (`AuthRepository.swift:129-140`)
- Google (`AuthRepository.swift:107-126`)
- 이메일·비밀번호 (`AuthRepository.swift:148-167`)
- 이메일 링크 (`AuthRepository.swift:170-194`)

Apple 로그인은 `identityToken`과 `email`만 읽고 `authorizationCode`는 읽지 않는다(`parentodo-ios/Parentodo/Sources/Views/Auth/LoginView.swift:134-145`). `rg "authorizationCode|revokeToken"`은 Sources와 `functions/src`에서 0건이다. 그래서 토큰 폐기에는 삭제 시점의 Apple 재로그인이 꼭 필요하다.

dev와 prod 앱은 같은 Firebase 프로젝트를 쓴다. `parentodo-ios/GoogleService-Info-dev.plist`와 `GoogleService-Info-prod.plist`의 `PROJECT_ID`는 둘 다 `parentodo-4e4c6`이다. Auth 사용자 풀이 하나이므로 uid 하나가 두 DB 모두에 데이터를 가질 수 있다. 삭제는 두 DB를 모두 훑어야 한다.

`firebase.json`은 `(default)` DB에도 같은 Rules를 배포한다. 하지만 callable이 받는 DB는 운영에서 `parentodo-dev`, `parentodo-prod` 둘뿐이고, `(default)`는 에뮬레이터에서만 더해진다(`functions/src/index-shared.js:8-11`). 운영 `(default)` DB에 사용자 데이터가 있는지는 확인하지 않았다(**미검증**, 콘솔 확인 필요).

## 3. 사용자별·가족별 저장 데이터

규칙 파일은 `parentodo-ios/firestore.rules`다(`firebase.json`이 세 DB 모두에 이 파일을 쓴다). 계약 문서는 [[policies/domain/firestore-data-model-contract]]다.

### 3.1 Firestore 컬렉션

| 경로 | uid·개인정보 필드 | 읽는 사람 | 지금 삭제 경로 |
|---|---|---|---|
| `users/{uid}` | 문서 id = uid, `email`, `signUpDate`, `lastLoginDate`, `lastLoginCity`, `lastLoginCountry`, `locale`, `attConsentStatus`, `family_id`, `member_id` (`firestore.rules` `validUserCore`) | 본인 | 없음. 클라이언트 삭제 거부(`firestore.rules`의 `users/{uid}` `allow delete: if false`) |
| `family/{fid}` | `created_by`, `user_ids`, `active_parent_user_ids`, `archived_parent_user_ids`, `deletion_requested_by` (`firestore.rules:1429-1436`) | 가족 공유 | 가족 purge 때만 |
| `family/{fid}/members/{mid}` | 부모의 `user_id`, `name`, `archived_by`. 아이의 `name`, `gender`, `birth_date` (`firestore.rules:1103-1108`) | 가족 공유 | 가족 purge 때만 |
| `family/{fid}/todos/{tid}` | `updated_by`, `completed_by`, `archived_by`는 **Member id**. 자유 입력 `title`, `memo` | 가족 공유 | 아카이브 30일 뒤, 또는 가족 purge |
| `family/{fid}/operations/{oid}` | `actor_uid`, `actor_member_id` (`firestore.rules:993-1011`) | 가족 공유 | 끝난 것은 7일 뒤(`functions/src/lifecycle-retention.js:2`) |
| `family/{fid}/invites/{token}` | `created_by`(초대한 uid), `used_by`(수락한 uid) (`functions/src/invites.js:44-54`) | 서버만 | 가족 purge 때만. 만료(7일) 뒤에도 남음 |
| `family/{fid}/customTodoReceipts/{tid}` | `actor_member_id` (`functions/src/custom-todos.js:33`) | 가족 공유 | 없음. purge 목록에 빠짐 |
| `family/{fid}/operationReceipts/{oid}` | 서버 영수증 (`functions/src/todo-lifecycle.js:142-169`) | 서버만 | 없음. purge 목록에 빠짐 |
| `inviteShortCodes/{code}` | `family_id`, `invite_token` (`functions/src/invites.js:39-43`) | 서버만 | 없음 |
| `inviteLookupRateLimits/{uid}` | 문서 id = uid (`functions/src/invites.js:90`) | 서버만 | 없음 |

가족 purge가 지우는 서브컬렉션 목록은 `functions/src/lifecycle-retention.js:7-16`의 `FAMILY_HARD_DELETE_SUBCOLLECTIONS`다. 이 목록에 `customTodoReceipts`와 `operationReceipts`가 없다. 그래서 두 서브컬렉션은 가족 문서가 지워진 뒤에도 남는다. 계정 삭제와 별개로 고쳐야 할 데이터 누수다.

### 3.2 가족 구조에서 중요한 사실

- 가족을 만든 부모의 Member 문서 id는 uid 그 자체다(`firestore.rules:1184-1186`, `validBootstrapParentCreate`). 초대로 들어온 부모의 Member id는 무작위다(`functions/src/invites.js:165-179`). 그래서 만든 사람의 uid는 Member 경로와, 그 Member를 가리키는 Todo의 `updated_by`·`completed_by`·`archived_by`에도 들어 있다.
- 소유자 역할은 없다. `created_by`는 정보용이고 아무 권한 판단도 하지 않는다. 부모 수에는 제한이 없다.
- "가족 나가기"는 클라이언트 트랜잭션 하나다(`parentodo-ios/Parentodo/Sources/Repositories/FamilyDeletionLifecycle+Feature.swift:91-140`).
  - 가족 문서: uid를 `user_ids`·`active_parent_user_ids`에서 빼고 `archived_parent_user_ids`에 넣는다. 남은 활성 부모가 없으면 `deleted_at`, `scheduled_hard_delete_at`(30일 뒤), `deletion_requested_by`를 쓴다.
  - Member 문서: `archived_at`, `archived_by = uid`, `deletion_reason = "selfLeft"`.
  - `users/{uid}`: `family_id`, `member_id`를 null로.
- 나간 Member의 pending Todo는 `cascadeMemberArchive` 트리거가 아카이브한다(`functions/src/member-cascade.js:169-200`).
- 가족 purge(`purgeExpiredDeletedFamilies`, 24시간마다)는 활성 부모가 없고 `scheduled_hard_delete_at`이 지난 가족만 지운다(`functions/src/maintenance.js:69-98`).
- `docs/data-model-decisions.md:705-708`, `:1036-1045`에 Auth `onDelete` 트리거 설계(Case A 마지막 부모, Case B 다른 부모가 남음)와 `deletion_reason = accountDeleted`가 있다. 이 문서는 역사 기록이며 구현되지 않았다. `rg "getAuth|admin\.auth|onDelete" functions/src`는 0건이다.

### 3.3 기기 안 데이터

- **Firestore 오프라인 캐시.** 디스크에 가족·Member·Todo 문서를 저장한다(`parentodo-ios/Parentodo/Sources/App/FirestoreCachePolicy.swift:4-6`). `clearPersistence` 호출은 0건이다.
- **UserDefaults.** `com.parentodo.pendingSignInEmail`(이메일), `home.categoryOrder`, `home.hiddenCategories`, `debug_childBirthDate`, `guide_ended_notices`(가족 id 포함) (`parentodo-ios/Parentodo/Sources/Store/PreferenceStore.swift:9-15`, `Store/GuideEndedNoticeLog.swift:90`).
- **파일.** `Documents/habit_streaks.json` (`parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator.swift:100-102`).
- **로컬 알림.** 예약된 리마인더. 로그아웃은 지우지 않는다.
- **Siri·AppIntents.** 실행 때 현재 uid로 가족을 읽을 뿐, 저장하거나 donate하는 데이터가 없다(`parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift:24-27`). App Group, 위젯, 자체 Keychain 항목도 없다.
- 로그아웃은 Auth·Google 로그아웃, Crashlytics userID, 대기 이메일, 메모리 상태만 지운다(`parentodo-ios/Parentodo/Sources/Repositories/AuthRepository.swift:200-206`).

### 3.4 서버 밖 식별자

- **Crashlytics.** 로그인 뒤 `setUserID(uid)`를 호출한다(`parentodo-ios/Parentodo/Sources/ViewModels/LoginViewModel.swift:114`). 크래시 기록은 90일 보관된다(1.6절).
- **Analytics.** `setUserID`는 쓰지 않는다. 사용자 속성 `family_id`에 가족 id를 넣는다(`parentodo-ios/Parentodo/Sources/Repositories/AnalyticsRepository.swift:20, 45-47`).
- **Cloud Logging.** 모든 callable 로그에 uid가 찍힌다(`functions/src/callable-logging.js:21-27`). 로그 버킷 보관 기간은 확인하지 않았다.

### 3.5 없는 것

- 원격 푸시와 FCM 토큰은 없다. 리마인더는 로컬 알림이다.
- 인앱 결제는 없다. `functions/src/subscriptions.js`는 Guide 구독이며 결제가 아니다.
- 감사 로그 컬렉션은 없다.

## 4. 어려운 부분: 두 부모가 공유하는 가족

삭제하는 부모를 A, 남는 부모를 B라고 부른다.

| 항목 | 선택지 | 쓰는 것 | 남는 것 |
|---|---|---|---|
| 가족에 B가 있음 | (a) 나가기와 같게 처리 | 나가기 3종 쓰기 | A의 Member 이름·uid, 가족 배열의 uid, Todo의 Member id |
| | (b) 나가기 + 익명화 (**추천**) | 나가기 3종 + A Member의 `name = ""`, `user_id = null`, `archived_by = "system"`, `deletion_reason = accountDeleted`(제안 값), 가족 배열·`created_by`에서 uid 제거 | Todo 내용과 Member 문서 자리. 만든 부모면 Member 문서 id에 uid가 남음 |
| | (c) A의 Member 문서 삭제 | 기존 `cascadeMemberHardDelete`가 그 Member 대상 Todo를 정리 | B의 화면에서 A 대상 Todo가 사라짐 |
| 만든 부모의 Member id = uid | (i) 남김 | 없음 | 경로 안의 uid 문자열. 가족 밖에서는 이 uid로 아무것도 찾을 수 없음 |
| | (ii) 새 id로 옮김 | Member 문서 복사, 그 Member를 가리키는 Todo·구독·영수증 필드 재기록 | 없음. 쓰기 양이 많고 동기화 중인 B 기기와 충돌 위험 |
| A가 마지막 부모 | (1) 지금처럼 30일 대기 후 purge | 나가기 쓰기 | 30일 동안 전체 가족 데이터. A의 Auth가 없어 아무도 복구할 수 없음 |
| | (2) 즉시 purge (**추천**) | `scheduled_hard_delete_at = now`로 쓰고 기존 purge 로직을 바로 실행 | 없음 |
| 아이 Member | B가 있으면 가족 데이터로 둠 | 없음 | 아이 Member 전체 |
| | A가 마지막이면 가족과 함께 지움 | 가족 purge | 없음 |
| 초대 | A가 만든 미사용 초대와 short code 삭제, 사용된 초대의 A uid를 null로 | 초대·`inviteShortCodes` 삭제, `created_by`·`used_by` null | 다른 부모가 만든 초대 |
| `operations.actor_uid` | (a) 7일 정리에 맡김 (b) 즉시 null | (a) 없음 (b) `actor_uid = null` | (a) 최대 7일간 uid |
| `inviteLookupRateLimits/{uid}`, `users/{uid}` | 지움 | 두 문서 삭제 | 없음 |
| 기기 | 전부 지움 | 로그아웃, Firestore `terminate` 뒤 `clearPersistence`, UserDefaults 키·`habit_streaks.json`·예약 알림 삭제 | 없음 |
| Crashlytics·Analytics | (a) 기기 식별자만 비움 (b) GA `submitUserDeletion`도 호출 | userID·`family_id` 속성 비움 | (a) Crashlytics 90일, GA 기록 |

익명화한 부모 Member는 Rules를 통과해야 B의 기기가 그 문서를 계속 고칠 수 있다. `validMember`(`parentodo-ios/firestore.rules:1103-1115`)는 `user_id = null`을 허용하지만, `archived_at`이 있으면 `archived_by`가 문자열이어야 한다. 그래서 uid 대신 기존 값 `"system"`(`functions/src/lifecycle-retention.js:38`)을 넣는다. `deletion_reason` 값은 `validMember`가 검사하지 않는다. B 기기의 앱이 `user_id`가 null인 부모 Member를 제대로 그리는지는 확인하지 않았다.

Apple 안내는 "다른 사람과 공유한 사용자 생성 콘텐츠도 지워야 한다"고 한다. A가 만든 Todo의 `title`과 `memo`가 여기에 해당하는지가 가장 큰 판단이다. Todo는 아이를 위한 가족 공동 기록이라서, 지우면 B의 일정이 깨진다. 추천은 Todo를 가족에 남기고 작성자 연결만 끊는 것이다. 확인 화면에서 "공유 가족의 할 일은 가족에게 남습니다"라고 알린다. 이 해석에는 심사 위험이 있으므로 오너 질문 Q1로 둔다.

## 5. 제안 설계

### 5.1 왜 트리거가 아니라 callable인가

Auth 삭제 트리거는 사용자가 이미 사라진 뒤에 돈다. 실패해도 앱이 사용자에게 알릴 수 없고, 재시도 주체도 없다. callable은 사용자가 아직 인증된 상태에서 돌기 때문에 단계별 실패를 앱에 돌려줄 수 있다. Auth 삭제를 맨 마지막에 하면 중간에 실패해도 같은 사용자가 다시 호출할 수 있다.

트리거는 콘솔에서 사용자를 직접 지운 경우를 위한 안전망으로만 둔다. 6.6.0에는 v1 `auth.user().onDelete`만 있으므로, 안전망은 나중에 따로 결정한다.

### 5.2 흐름

1. 사용자가 **설정 > 계정 > 계정 삭제**를 누른다(제안 위치). 확인 화면에서 지워지는 것과 가족에 남는 것을 알린다.
2. 앱이 재인증한다. Apple 사용자는 Apple 재로그인으로 `authorizationCode`를 받고 `Auth.auth().revokeToken(withAuthorizationCode:)`를 호출한다. 다른 제공자는 Q4 결정을 따른다.
3. 앱이 `deleteAccount`(제안) callable을 호출한다. 서버는 다음 순서로 일한다.
   1. 최상위 `accountDeletions/{uid}`(제안)에 요청 기록을 만들거나 이어서 연다. 상태는 `started`, `data_deleted`, `auth_deleted`다.
   2. `parentodo-dev`, `parentodo-prod` 각각에서 `users/{uid}`로 가족을 찾고, 4절 표대로 가족을 처리한다. 쓰기는 모두 "null로 만들기"와 "삭제"라서 두 번 실행해도 결과가 같다.
   3. `inviteLookupRateLimits/{uid}`, A가 만든 미사용 초대와 short code, `users/{uid}`를 지운다.
   4. 상태를 `data_deleted`로 바꾼다.
   5. Admin SDK `deleteUser(uid)`를 호출하고 상태를 `auth_deleted`로 바꾼다. 이미 없는 사용자 오류는 성공으로 본다.
4. 앱이 기기 데이터를 지우고 로그인 화면으로 간다.
5. 매일 도는 정리 작업(제안)이 `started`나 `data_deleted`에 멈춘 요청을 다시 실행한다. 사용자가 앱을 지운 뒤에도 삭제가 끝난다.

가족 단위 lifecycle operation 저장소(`functions/src/lifecycle-operations-store.js`)는 쓸 수 없다. 이 저장소는 `family/{fid}/` 아래에 있어서 가족 purge 때 함께 지워지고, 가족이 없는 사용자에게는 없다. 그래서 요청 기록은 최상위에 둔다.

### 5.3 감사 기록

`accountDeletions/{uid}`(제안)를 감사 기록으로도 쓴다. 이 문서는 사용자가 속한 앱 환경의 DB(prod 앱이면 `parentodo-prod`)에 둔다. 문서 id가 uid이므로 완료 뒤에는 개인정보가 남는다. 추천은 완료 30일 뒤에 문서를 지우고, 그 전에는 상태·시각·처리한 DB 목록만 두는 것이다(Q6).

### 5.4 App Review 대응

- 버튼은 설정 화면의 계정 영역에 둔다. 가족 나가기와 별개 버튼이다. 현재 설정 섹션은 `parentodo-ios/Parentodo/Sources/Views/Setting/SettingView+Sections.swift`에 있다.
- App Review Notes에 경로(설정 > 계정 > 계정 삭제)와 데모 계정을 적는다.
- 데모 계정은 심사 중 지워질 수 있으므로 이메일·비밀번호 계정 두 개를 준비한다(추정. 심사 절차는 확인하지 않았다).

## 6. 오너 질문

**Q1. 공유 가족에 남는 할 일을 어떻게 할까?**
- (a) 가족에 남기고 작성자 연결만 끊는다. 확인 화면에서 알린다.
- (b) A가 만든 Todo를 모두 지운다.
- 추천 (a). Todo는 아이를 위한 가족 기록이고, 지우면 B의 일정이 깨진다. Apple 안내의 공유 콘텐츠 문장 때문에 거절 위험이 남는다. 거절되면 (b)로 바꿀 수 있게 서버 단계를 분리해 둔다.

**Q2. 마지막 부모가 지우면 가족을 언제 지울까?**
- (a) 즉시 purge.
- (b) 지금처럼 30일 대기.
- 추천 (a). Auth가 사라지면 아무도 복구할 수 없어서 30일 대기는 데이터만 남긴다. 역사 설계(`docs/data-model-decisions.md:1036-1045`)는 (b)였다. 그 설계는 Auth 삭제 뒤 복구 주체가 없다는 점을 다루지 않았다.

**Q3. 만든 부모의 Member id(= uid)를 어떻게 할까?**
- (a) 남긴다. 가족 안에서만 보이는 무작위 문자열이고, Auth 삭제 뒤에는 아무것도 가리키지 않는다.
- (b) 새 id로 옮기고 참조를 모두 고쳐 쓴다.
- 추천 (a). 개인정보 위험은 낮고, (b)는 동기화 중인 다른 부모 기기와 충돌하는 큰 쓰기다. 장기적으로는 가족 생성 때 Member id를 무작위로 만드는 편이 낫다(별도 이슈).

**Q4. Apple 외 제공자에 재인증을 요구할까?**
- (a) 확인 화면만. Admin `deleteUser`는 최근 로그인 조건이 없다.
- (b) 모든 제공자에 재로그인. 이메일 링크 사용자는 메일을 한 번 더 받아야 한다.
- (c) 서버가 ID 토큰의 `auth_time`을 보고 오래됐을 때만 재로그인.
- 추천 (c). 남의 폰을 집은 사람이 계정을 지우는 사고를 막으면서, 방금 로그인한 사용자는 바로 지울 수 있다. 기준 시간은 오너가 정한다.

**Q5. Apple 쪽 설정은 되어 있나?**
- Firebase 콘솔 Apple 제공자 설정의 "Services ID and OAuth code flow configuration" 절이 채워져 있어야 `revokeToken`이 동작한다(1.3절 출처).
- 개발자 계정이 한국 기반이면, Apple은 새 Services ID 등록 때 서버 간 알림 엔드포인트를 요구한다. 출처: https://developer.apple.com/support/offering-account-deletion-in-your-app/ ("developers based in the Republic of Korea must provide a server‑to‑server notification endpoint when registering a new Services ID"). Apple은 이 엔드포인트로 `consent-revoked`(앱 사용 동의 철회)와 `account-deleted`(Apple 계정 삭제 요청) 이벤트를 JWS로 보낸다. 출처: https://developer.apple.com/documentation/signinwithapple/processing-changes-for-sign-in-with-apple-accounts . 이 이벤트로 같은 `deleteAccount` 서버 단계를 돌릴 수 있다.
- 추천: 오너가 콘솔 설정을 확인한다. 알림 엔드포인트는 Services ID 등록에 필요할 때 같이 만든다.

**Q6. 감사 기록을 얼마나 둘까?**
- (a) 완료 즉시 삭제.
- (b) 완료 30일 뒤 삭제.
- (c) uid 해시만 남겨 오래 보관.
- 추천 (b). 지원 문의에 답할 근거를 남기면서 개인정보를 오래 두지 않는다. 법적 보관 의무가 있는지는 오너가 법률 자문으로 확인한다.

**Q7. Analytics·Crashlytics 서버 기록을 지울까?**
- (a) 기기 식별자만 비우고 Crashlytics 90일 보관에 맡긴다.
- (b) GA `submitUserDeletion`도 호출한다. 앱이 GA `userId`를 쓰지 않으므로 `appInstanceId`를 서버에 넘겨야 한다.
- 추천 (a), 그리고 개인정보처리방침에 보관 기간을 적는다. GA 기록에는 uid가 없고 가족 id 속성만 있다.

**Q8. 삭제 전 데이터 내보내기를 줄까?**
- [[plans/data-model/export-feature]]는 아직 구현되지 않았다. 5.1.1(v)는 내보내기를 요구하지 않는다.
- 추천: 이번 범위에서 뺀다.

## 7. 계정 삭제와 별개로 발견한 문제

- `customTodoReceipts`와 `operationReceipts`가 `FAMILY_HARD_DELETE_SUBCOLLECTIONS`에 없어서 가족 purge 뒤에도 남는다(`functions/src/lifecycle-retention.js:7-16`).
- `inviteShortCodes`는 만료돼도 지워지지 않는다.
- 로그아웃이 Firestore 디스크 캐시와 예약 알림을 지우지 않는다. 같은 기기에서 다른 계정으로 로그인하면 이전 가족 데이터가 디스크에 남아 있다.

이 셋은 이슈로 따로 등록할 대상이다.

## 8. 남은 확인 사항

- 운영 `(default)` DB에 사용자 데이터가 있는지(미검증).
- B 기기가 `user_id`가 null인 부모 Member를 제대로 보여주는지(미검증).
- Cloud Logging 로그 버킷 보관 기간(미확인).
- 설정 화면의 실제 위치와 문구는 디자인 결정이 필요하다.
