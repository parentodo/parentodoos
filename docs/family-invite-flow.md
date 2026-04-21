# 가족 초대 플로우 (Family Invite Flow)

> **날짜**: 2026-03-29
> **상태**: Phase 1 구현 완료
> **브랜치**: feature/family-invite

## 개요

Firebase Dynamic Links 종료(2025.08.25) 이후, Parentodo 가족 초대를 위한 DIY deferred deep link 시스템.
서드파티 없이 Firebase Hosting + Firestore 위에 직접 구현.

## 3단계 폴백 전략

| 단계 | 방법 | 구현 상태 |
|:----:|------|:---------:|
| 1 | 핑거프린트 매칭 (IP+UA+30분) | Phase 3 예정 |
| 2 | PasteButton (클립보드, 다이얼로그 없음) | Phase 2 예정 |
| 3 | 6자리 초대 코드 수동 입력 | ✅ Phase 1 완료 |

---

## 초대 생성 → 수락 전체 플로우

```mermaid
flowchart TD
    A["기존 사용자\n(Settings 화면)"] -->|"'+' 버튼 탭"| B["createInvite()"]
    B --> C["Firestore에 invite 문서 생성\nfamily/{id}/invites/{token}"]
    C --> D["Share Sheet 표시\nhttps://parentodo-4e4c6.firebaseapp.com/invite/{token}"]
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
    R --> S["joinFamily()\ncreateFamily() 대신"]
    S --> T["가족 합류 완료 ✅\n→ Tutorial → Main"]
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
        [*] --> ChildCount
        ChildCount --> ChildProfile
        ChildProfile --> InviteCheck

        state InviteCheck <<choice>>
        InviteCheck --> JoinFamily: inviteToken 있음
        InviteCheck --> TodoSetSelection: inviteToken 없음

        TodoSetSelection --> CreateFamily
        CreateFamily --> SetOnboarded
        JoinFamily --> SetOnboarded
        SetOnboarded --> [*]
    }

    Onboarding --> Tutorial
    Tutorial --> Main

    ATT_Check --> ATT: notDetermined
    ATT_Check --> Main: 이미 결정됨
    ATT --> Main
```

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
    }

    MEMBERS {
        string id PK
        string name
        string gender
        date birth_date
        string role "parent | child"
        string user_id FK
    }

    INVITES {
        string token PK "= document ID"
        string family_id FK
        string created_by FK
        string short_code "토큰 마지막 6자"
        timestamp expires_at "생성 후 7일"
        boolean used
        string used_by FK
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
| 초대 해석 | `RootView.swift` | `resolveInviteIfNeeded()` → Firestore lookup |
| 가족 합류 | `OnboardingFlowView.swift` | invite 분기 → `joinFamily()` |
| Firestore | `FamilyRepository.swift` | `createInvite`, `lookupInvite`, `joinFamily` |
| 웹 랜딩 | `parentodo-web/public/invite.html` | 정적 HTML, 코드 표시 |
| 라우팅 | `firebase.json` | `/invite/**` → `invite.html` |
| 보안 | `firestore.rules` | 컬렉션별 접근 제어 |

## 보안 모델

- **invite 토큰**: Firestore auto-ID (20자) — brute-force 불가
- **short_code**: 표시용 (토큰 마지막 6자) — lookup은 collectionGroup 쿼리
- **Firestore rules**: 인증된 사용자만 invite 읽기/생성 가능
- **일회용**: `joinFamily` 시 invite를 `used: true`로 마킹
- **만료**: 7일 후 자동 만료 (앱에서 `expires_at` 검증)

## Phase 로드맵

### Phase 1 (완료) — 6자리 코드 입력
- 정적 웹 랜딩 페이지
- 앱 내 joinFamily 로직
- SettingView 초대 생성 + Share Sheet

### Phase 2 (예정) — PasteButton
- 웹 페이지: JS `navigator.clipboard.writeText(token)` 추가
- iOS: SwiftUI `PasteButton`으로 클립보드에서 토큰 읽기
- 시스템 "붙여넣기 허용" 다이얼로그 없음

### Phase 3 (예정) — 핑거프린트 매칭
- Cloud Function: IP 해싱 + `pending_invites` 저장
- 앱 첫 실행 시 자동 매칭 (사용자 액션 없음)
- GA4 이벤트로 매칭 성공률 측정

## Related
- [[firestore-region-strategy]]
- [[architecture/FamilyRepository]]
