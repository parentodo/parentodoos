# AppState

**Kind:** App
**Source:** parentodo-ios/Parentodo/Sources/App/AppState.swift

## Responsibility

앱 전체 네비게이션 흐름(`splash → start → login → onboarding → tutorial → att → main`)을 `AppFlow` enum으로 관리한다. 딥링크에서 수신한 매직링크 URL과 초대 토큰을 임시 보관한다.

## Key relationships

- [[policies/product/user-state-diagram]]
- [[architecture/HomeViewModel]]
- [[architecture/AuthRepository]]

## Notes

- `@Observable @MainActor`로 선언되어 `@Environment`를 통해 앱 전역에서 접근된다.
- `pendingMagicLinkURL`과 `pendingInviteToken`은 딥링크 수신 시 설정되고, 적절한 플로우에서 소비 후 `nil`로 초기화해야 한다.
- `OnboardingState`도 같은 파일에 정의되어 있으며 온보딩 단계별 상태를 독립적으로 관리한다.
- `MainTab`은 4개 탭(`home`, `contents`, `status`, `setting`)의 라우팅 값을 정의한다. 실제 탭 라벨·아이콘은 `MainTabView`에서 String Catalog 키(`tab.home`, `tab.guides`, `tab.status`, `tab.settings`)와 SF Symbol로 렌더링한다. Activity 탭과 그 데이터는 2026-11-06 제거됐다(`docs/figma-sync/design-decisions.md` D-22).
