## D-26 로그인 제공자 버튼의 글꼴 일치

- 대상: 로그인 시트의 "Sign in with Apple"(`ASAuthorizationAppleIDButton`)과 "Sign in with Google"(커스텀 행).
- 모호한 점: Apple 네이티브 버튼은 시스템 폰트(SF)로 그려지고 Google 행은 `.zenMaruMedium(16, relativeTo: .headline)` 으로 그려져, 나란히 놓으면 글꼴과 크기가 다르다. D-23 은 Apple 네이티브 버튼을 소셜 그룹의 닻으로 유지하도록 정했다.
- 결정: Apple 버튼은 네이티브 `ASAuthorizationAppleIDButton` 을 유지하고, Google 행의 라벨만 시스템 폰트 19pt medium(`@ScaledMetric`, `.headline` 기준)으로 바꾼다. 레이아웃·접근성 식별자·라이트 고정은 건드리지 않는다.
- 근거: Sign in with Apple HIG 는 제공된 브랜드 버튼 모양과 동등한 노출을 요구한다. Apple 버튼을 커스텀 zenMaru 컨트롤로 바꾸면 심사 리스크가 생긴다. Google 행에는 그런 브랜드 버튼 규칙이 없으므로 시스템 폰트로 맞추는 쪽이 리스크 없이 두 버튼을 같은 무게로 보이게 한다. 대가는 Google 라벨에서 zenMaru 음색이 사라지는 것이다.
