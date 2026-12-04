# 가족 초대 플로우 (Family Invite Flow)

> **날짜**: 2026-03-29
> **상태**: 구현 갱신됨 (2026-08-17 기준: Universal Link/커스텀 URL + 6자리 코드 + 조회/수락 callable)
> **브랜치**: `dev/build`

## 개요

Firebase Dynamic Links 종료(2025.08.25) 이후, Parentodo 가족 초대를 위한 DIY deferred deep link 시스템.
서드파티 없이 Firebase Hosting + Firestore 위에 직접 구현.

## 3단계 폴백 전략

| 단계 | 방법 | 구현 상태 |
|:----:|------|:---------:|
| 1 | 핑거프린트 매칭 (IP+UA+30분) | Phase 3 예정 |
| 2 | Universal Link / 커스텀 URL로 invite token 전달 | ✅ 구현 |
| 3 | 6자리 초대 코드 수동 입력 | ✅ Phase 1 완료 |

> 보안/심사 정책: iOS `Sources/`에서 `UIPasteboard` 사용은 금지한다. 커밋 훅 검사 `scripts/verify/check-ios-source-scans.js`의 `PASTEBOARD` 규칙이 Pasteboard API 재도입을 차단하므로 PasteButton/클립보드 기반 초대는 현재 로드맵에서 제외한다.

---

## 초대 생성 → 수락 전체 플로우

```mermaid
flowchart TD
    A["기존 사용자\n(Settings 화면)"] -->|"'+' 버튼 탭"| B["createFamilyInvite callable"]
    B --> C["서버가 Invite 생성\nfamily/{id}/invites/{token}"]
    C --> D["Share Sheet 표시\nprod: /invite/{token}?c={shortCode}\ndev: /dev/invite/{token}?c={shortCode}"]
    D -->|"카카오톡/문자/DM으로 공유"| E["피초대자가 링크 클릭"]

    E --> F{"앱 설치됨?"}
    F -->|Yes| G["Universal Link로 앱 열림\nonOpenURL/onContinueUserActivity"]
    F -->|No| H["Firebase Hosting\n정적 웹페이지 로드"]

    H --> I["6자리 코드 표시\n+ App Store 링크"]
    I --> J["App Store에서 설치"]
    J --> K["앱 첫 실행"]

    G --> L["AppState.pendingInviteToken = token"]
    K --> M["가입 (Google/Apple/Email)"]
    M --> N["RootView: resolveInviteIfNeeded()"]
    L --> N

    N --> O{"온보딩 완료?"}
    O -->|No| P["온보딩 진입\n(inviteToken 전달)"]
    O -->|Yes| Q["'이미 가족에 속해있습니다'\n메시지 표시 → 메인"]

    P --> R["childCount → childProfile"]
    R --> S["GuideSelection에서 Guide를 선택하고 완료\ninviteToken 또는 코드 invite면\nacceptJoinFamily callable 실행"]
    S --> T["가족 합류 완료 ✅\n→ Tutorial → ATT → Main"]

    M --> U["초대 토큰 없음"]
    U --> V["InvitePromptView"]
    V -->|"코드 있음"| W["InviteCodeEntryView\nlookupFamilyInvite callable"]
    W --> R
    V -->|"코드 없음"| X["childCount → childProfile\n→ GuideSelection"]
    X --> Y["선택한 Guide의 Todo 생성\n→ Tutorial → ATT → Main"]
```

## 앱 상태 다이어그램

```mermaid
stateDiagram-v2
    [*] --> Splash
    Splash --> CheckSession

    state CheckSession {
        [*] --> CheckAuth
        CheckAuth --> HasSession: 세션 있음
        CheckAuth --> NoSession: 세션 없음
        HasSession --> ResolveInvite: pendingInviteToken?
        ResolveInvite --> CheckOnboarded
    }

    NoSession --> Login
    Login --> CheckOnboarded: 가입/로그인 완료

    state CheckOnboarded <<choice>>
    CheckOnboarded --> Onboarding: 온보딩 미완료
    CheckOnboarded --> OnboardedWithInvite: 온보딩 완료 + 초대 있음
    CheckOnboarded --> ATT_Check: 온보딩 완료 + 초대 없음

    OnboardedWithInvite --> Main: "이미 가족에 속해있습니다"

    state Onboarding {
        [*] --> InvitePrompt: inviteToken 없음
        [*] --> ChildCount: inviteToken 있음
        InvitePrompt --> InviteCodeEntry: 6자리 코드 입력
        InviteCodeEntry --> ChildCount: invite 해석 성공
        InvitePrompt --> ChildCount: 초대 없음
        ChildCount --> ChildProfile
        ChildProfile --> GuideSelection
        GuideSelection --> JoinFamily: inviteToken 또는 코드 invite + 완료 버튼 (저장 중 화면)

        GuideSelection --> GuidePreview: Guide 카드 탭
        GuidePreview --> GuideSelection: Add/Remove 확정 또는 Cancel
        GuideSelection --> CreateFamily: invite 없음 + 선택된 Guide가 1개 이상 + 완료 버튼
        CreateFamily --> SetOnboarded: 가족 생성 및 선택 Guide Todo 생성 성공
        JoinFamily --> SetOnboarded: 가족 합류 및 선택 Guide Todo 생성 성공
        SetOnboarded --> [*]
    }

    Onboarding --> Tutorial
    Tutorial --> ATT

    ATT_Check --> ATT: notDetermined
    ATT_Check --> Main: 이미 결정됨
    ATT --> Main
```

> **v1 변경 (2026-12-03):** v1 온보딩은 아이 프로필에서 끝나므로 위 `Onboarding` 상태의 `GuideSelection` 단계가 없다. 아이 프로필 완료 뒤 초대가 있으면 `acceptJoinFamily`로, 없으면 가족 생성으로 바로 이어진다. 결정 기록은 [[figma-sync/decisions/D-37-guide-parked-v1]]에 있다.

## Firestore 스키마

```mermaid
erDiagram
    USERS {
        string uid PK
        string email
        string family_id FK
        string member_id FK
        boolean onboarded
        timestamp signUpDate
        timestamp lastLoginDate
    }

    FAMILY {
        string id PK
        string created_by FK
        array user_ids
        array active_parent_user_ids
        array archived_parent_user_ids
        timestamp deleted_at
        timestamp scheduled_hard_delete_at
    }

    MEMBERS {
        string id PK
        string name
        string gender
        date birth_date
        boolean is_born "child/extended에서 사용; parent는 없을 수 있음"
        string role "parent | child | extended"
        string user_id FK
        timestamp archived_at
        string archived_by FK
        string deletion_reason
    }

    INVITES {
        string token "= document ID"
        string family_id FK
        string created_by FK
        string short_code "6자리 숫자 코드"
        timestamp expires_at "생성 후 7일"
        boolean used
        string used_by FK
    }

    INVITE_SHORT_CODES {
        string short_code PK
        string family_id FK
        string invite_token FK
        timestamp created_at
    }

    INVITE_LOOKUP_RATE_LIMITS {
        string uid PK
        timestamp window_started_at
        int attempt_count
        timestamp updated_at
    }

    FAMILY ||--o{ MEMBERS : "has"
    FAMILY ||--o{ INVITES : "has"
    USERS }o--|| FAMILY : "belongs to"
    USERS }o--|| MEMBERS : "linked as"
```

## 컴포넌트 매핑

| 컴포넌트 | 파일 | 역할 |
|----------|------|------|
| 초대 생성 | `SettingView.swift` | "+" 버튼 → `createInvite()` → Share Sheet |
| URL 수신 | `ParentodoApp.swift` | `onOpenURL` + `onContinueUserActivity` |
| 토큰 저장 | `AppState.swift` | `pendingInviteToken: String?` |
| 초대 해석 | `RootView.swift` | `resolveInviteIfNeeded()` → 인증된 `lookupFamilyInvite` callable |
| 가족 합류 | `OnboardingFlowView.swift`, `OnboardingFlowViewModel.swift` | Universal Link invite는 `invitePrompt`를 건너뛰고, 코드 입력 invite는 `InviteCodeEntryView`에서 해석한다. 두 경로 모두 자녀 정보와 Guide 선택 후 완료 버튼을 눌러 ViewModel이 `FamilyRepository.joinFamily()`를 호출 |
| 서버 수락 | `functions/index.js`, `functions/src/firestore-adapter.js` | `acceptJoinFamily` callable → Family/User/Member/invite 트랜잭션 |
| Firestore / callable | `FamilyRepository.swift`, `FamilyInvite.swift`, `FamilyDeletionLifecycle.swift` | `createFamilyInvite`, `lookupFamilyInvite`, `acceptJoinFamily` callable 호출 |
| 웹 랜딩 | `parentodo-web/public/invite.html` | 정적 HTML, 코드 표시 |
| 라우팅 | `firebase.json` | `/invite/**` → `invite.html`, `/dev/invite/**` → `dev-invite.html` |
| 보안 | `firestore.rules` | 컬렉션별 접근 제어 |

## 보안 모델

- **invite 토큰**: 서버가 생성한 256-bit base64url document ID — brute-force 불가
- **short_code**: 표시용 6자리 숫자 코드 — 서버 transaction과 `inviteShortCodes/{shortCode}` reservation 문서로 충돌을 막고, 코드 lookup은 reservation 문서에서 Invite 경로를 확인한다. 공유 URL에는 `?c={shortCode}`로 포함되어 웹 랜딩 페이지가 코드를 표시한다.
- **Firestore rules**: `family/{familyId}/invites`와 top-level lookup 보조 컬렉션은 클라이언트 읽기/쓰기를 허용하지 않는다. 생성은 인증된 active parent만 호출할 수 있는 `createFamilyInvite`, 조회는 인증 사용자 전용 `lookupFamilyInvite`, 수락/갱신은 `acceptJoinFamily` callable에서만 수행한다.
- **조회 보호**: `lookupFamilyInvite`는 프로덕션에서 App Check를 요구하고 UID별 10분당 20회로 제한한다. 요청에는 token 또는 shortCode 중 정확히 하나만 포함해야 한다.
- **일회용**: `acceptJoinFamily` callable이 invite를 `used: true`로 마킹한다. 로컬 에뮬레이터 테스트도 callable HTTP 경계를 사용한다.
- **만료**: 7일 후 만료 (`lookupFamilyInvite`와 `acceptJoinFamily` callable 트랜잭션에서 `expires_at` 검증)

## Phase 로드맵

### Phase 1 (완료) — 6자리 코드 입력
- 정적 웹 랜딩 페이지
- `acceptJoinFamily` callable 기반 가족 합류 로직 (프로덕션과 로컬 테스트 모두 callable HTTP 경계 사용)
- SettingView 초대 생성 + Share Sheet

### 제외 — PasteButton / 클립보드
- `UIPasteboard`는 App Store Required Reasons API 리스크 때문에 사용하지 않는다.
- invite token 전달은 Universal Link/커스텀 URL과 6자리 코드 fallback을 사용한다.

### Phase 3 (예정) — 핑거프린트 매칭
- Cloud Function: IP 해싱 + `pending_invites` 저장
- 앱 첫 실행 시 자동 매칭 (사용자 액션 없음)
- GA4 이벤트로 매칭 성공률 측정

## Related
- [[research/domain/firestore-region-strategy]]
- [[architecture/FamilyRepository]]
