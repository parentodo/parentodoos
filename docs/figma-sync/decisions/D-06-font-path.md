## D-06 폰트 적용 경로

- 대상: `DSFont.swift` 와 `Font.zenMaru`.
- 모호한 점: 두 경로가 공존한다. DSFont 는 "Nunito, Pretendard" 를 선언하지만 번들에 없어 시스템 폰트로 떨어지고, 실제 화면은 SharedComponents 의 zenMaru 를 쓴다.
- 결정: 실제 화면 경로인 `Font.zenMaru` 계열을 단일 폰트 경로로 삼고, DSFont 는 Zen Maru Gothic 을 가리키도록 정정한다. 폰트 크기는 Figma 스케일(10/12/14/16/18/20/24/40)로 맞춘다.
- 근거: 번들에 있는 폰트만 렌더된다. 두 경로를 두면 같은 앱에서 서로 다른 글꼴이 나온다.
