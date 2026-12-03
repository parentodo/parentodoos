# 사용자 상태 다이어그램

[이전 문서](../../archive/superseded/2026-11-02/policies/product/user-state-diagram.md)는 역사 자료다. 로그아웃 외의 모든 분기는 이번 정적 대조 범위가 아니다.

앱의 인증 및 네비게이션 플로우를 나타내는 상태 다이어그램.

> **v1 변경 (2026-12-03):** v1 온보딩은 아이 프로필(`ChildProfile`)에서 끝난다. 아래 `Onboarding` 상태의 `GuideSelection`, `GuidePreview`, `CreateFamily`와 `JoinFamily` Guide Todo 생성 단계는 v1에 없다. 새 가족은 Guide 없이 만들어지고 Home은 빈 목록으로 시작한다. 아래 다이어그램은 현행 구현이다.

## AppFlow 상태 전이

```mermaid
stateDiagram-v2
    [*] --> Splash: 앱 시작

    Splash --> Start: 2초 후 (세션 없음)
    Splash --> CheckOnboarded: 세션 존재

    state CheckOnboarded <<choice>>
    CheckOnboarded --> CheckATT_returning: onboarded == true
    CheckOnboarded --> Onboarding: onboarded == false

    state CheckATT_returning <<choice>>
    CheckATT_returning --> ATT: ATT == notDetermined
    CheckATT_returning --> Main: ATT 이미 결정됨

    Start --> Login: "시작하기" 탭

    Login --> CheckOnboarded_fresh: 인증 성공
    state CheckOnboarded_fresh <<choice>>
    CheckOnboarded_fresh --> CheckATT_fresh: onboarded == true
    CheckOnboarded_fresh --> Onboarding: onboarded == false

    state CheckATT_fresh <<choice>>
    CheckATT_fresh --> ATT: ATT == notDetermined
    CheckATT_fresh --> Main: ATT 이미 결정됨

    state Login {
        [*] --> AuthIdle
        AuthIdle --> GoogleAuth: Google 로그인
        AuthIdle --> AppleAuth: Apple 로그인
        AuthIdle --> MagicLink: 이메일 링크 전송
        MagicLink --> WaitingLink: 링크 발송 완료
        WaitingLink --> PasswordFallback: 패스워드로 전환
        GoogleAuth --> AuthSuccess
        AppleAuth --> AuthSuccess
        MagicLink --> AuthSuccess: 링크 클릭
        PasswordFallback --> AuthSuccess
        AuthSuccess --> [*]
    }

    state Onboarding {
        [*] --> InvitePrompt: inviteToken 없음
        [*] --> ChildCount: inviteToken 있음
        InvitePrompt --> InviteCodeEntry: "코드가 있어요"
        InviteCodeEntry --> ChildCount: 코드 해석 성공
        InvitePrompt --> ChildCount: "초대 없이 시작"
        ChildCount --> ChildProfile: 다음
        ChildProfile --> GuideSelection: 프로필 완료
        GuideSelection --> JoinFamily: 완료 버튼 + invite 있음 (저장 중 화면)
        GuideSelection --> GuidePreview: Guide 미리보기 버튼
        GuidePreview --> GuideSelection: Todo 제목 미리보기 후 Add/Remove 확정 또는 Cancel
        GuideSelection --> CreateFamily: 완료 버튼 + invite 없음 + Guide 1개 이상 (저장 중 화면)
        CreateFamily --> [*]: createFamily 및 선택 Guide Todo 생성 성공 → 완료 화면 (onboarded=true 저장)
        JoinFamily --> [*]: joinFamily 및 선택 Guide Todo 생성 성공 → 완료 화면 (onboarded=true 저장)
    }

    Onboarding --> Tutorial: 온보딩 완료

    state Tutorial {
        [*] --> Page1
        Page1 --> Page2
        Page2 --> Page3
        Page3 --> Page4
        Page4 --> [*]: "Let's get started"
    }

    Tutorial --> ATT: ATT 동의 요청

    ATT --> Main: 동의/거부 후

    state Main {
        [*] --> Home
        Home --> Contents: 탭 전환
        Home --> Status: 탭 전환
        Home --> Setting: 탭 전환
        Contents --> Home: 탭 전환
        Status --> Home: 탭 전환
        Setting --> Home: 탭 전환
    }

    Main --> Login: 로그아웃 (확인 후)

    note right of Main
        로그아웃 시:
        1. Firebase Auth signOut
        2. Google SDK signOut
        3. AppState 초기화
        4. LoginViewModel 재생성
    end note
```

## 로그아웃 플로우 상세

```mermaid
stateDiagram-v2
    [*] --> SettingView: 설정 탭

    SettingView --> ConfirmDialog: "ログアウト" 탭
    ConfirmDialog --> SettingView: "キャンセル"
    ConfirmDialog --> SignOut: "ログアウト" 확인

    state SignOut {
        [*] --> FirebaseSignOut
        FirebaseSignOut --> GoogleSignOut: 성공
        FirebaseSignOut --> ErrorAlert: 실패
        GoogleSignOut --> ClearAppState: best-effort
        note right of GoogleSignOut: Future: LINE, OIDC
        ClearAppState --> ResetLoginVM
        ResetLoginVM --> [*]
    }

    state ClearAppState {
        [*] --> ClearUID: currentUserUID = nil
        ClearUID --> ClearMagicLink: pendingMagicLinkURL = nil
        ClearMagicLink --> SetLoginFlow: currentFlow = .login
        SetLoginFlow --> [*]
    }

    SignOut --> LoginScreen: 성공
    ErrorAlert --> SettingView: 에러 표시

    note right of LoginScreen
        RootView onChange 감지:
        old == .main && new == .login
        → 새 LoginViewModel 생성
        → resolvedInvite = nil
        → hasCheckedSession = true
    end note
```

## 재로그인 라우팅

```mermaid
stateDiagram-v2
    [*] --> AuthSuccess: 로그인 성공

    AuthSuccess --> CheckFirestore: checkOnboarded(uid)

    state CheckFirestore <<choice>>
    CheckFirestore --> CheckATT: onboarded == true
    CheckFirestore --> Onboarding: onboarded == false / 없음 / 네트워크 에러

    state CheckATT <<choice>>
    CheckATT --> ATTPrompt: ATT == notDetermined
    CheckATT --> MainScreen: ATT 이미 결정됨

    ATTPrompt --> MainScreen: 동의/거부

    note right of Onboarding
        안전한 기본값:
        Firestore 에러 시
        온보딩으로 라우팅
    end note
```

## Related
- [[policies/architecture/software-architecture]]
- [[policies/domain/family-invite-flow]]
- [[architecture/AppState]]
