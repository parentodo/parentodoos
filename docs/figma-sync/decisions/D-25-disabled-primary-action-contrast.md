## D-25 비활성 주 행동 버튼의 대비

- 대상: 로그인 시트의 주 행동 캡슐(`login-send-link-button`) 비활성 상태.
- 문제: `.plain` 버튼 스타일이 비활성 라벨에 약 50% 불투명도를 적용해 토큰 `#666666` 이 화면에서 `#AFAEAC` 로 그려졌다. 채움 `#F7F7F7` 은 크림 시트 `#F8F6EC` 와 1.01:1 이라 컨트롤 윤곽도 보이지 않았다. 캡처 측정값은 라벨/채움 2.07:1 이다.
- 결정: 비활성 채움은 기존 `onboardingBorder`(#E3E3E3, 시트 대비 1.18:1), 라벨은 기존 `onboardingPrimaryActionDisabledForeground`(#666666, 채움 대비 4.47:1)를 쓴다. 새 hex 를 만들지 않고 생성 파일도 건드리지 않는다. `LoginCapsuleButtonStyle` 로 `.plain` 스타일의 자동 흐림을 없애 토큰 값이 그대로 렌더되게 한다. 활성 상태는 그대로 `#FFAAAA` + `#242424` (8.56:1)다.
- 근거: 비활성은 회색 캡슐과 회색 글자로 읽히고, 활성 핑크 캡슐과 한눈에 구분된다. 라벨 대비는 3:1 기준을 넘는다.
- VoiceOver: XCUITest 에서 이메일이 빈 상태로 `login-send-link-button` 의 `isEnabled` 가 false, 입력 후 true 임을 단언해 접근성 트리의 비활성 상태를 확인했다.
