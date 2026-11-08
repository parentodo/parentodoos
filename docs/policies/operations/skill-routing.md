# 스킬 라우팅 (명시 호출)

스킬은 자동으로 발동하지 않는다. 아래 작업을 시작하기 전에 해당 스킬을 명시적으로 로드한다. 위임할 때는 **브리프 첫머리에 스킬 이름을 적는다.** 이름을 적지 않으면 워커 세션은 즉석에서 흉내내고, 그 사실은 어디에도 남지 않는다.

| 작업 | 먼저 로드할 스킬 |
|------|------------------|
| 화면·시각·레이아웃·인증 흐름의 디자인 결정 | `axiom-design` |
| 접근성 판정 (VoiceOver, Dynamic Type, 대비, 터치 타깃) | `axiom-accessibility` |
| SwiftUI 뷰 구현·수정·디버깅 | `axiom-swiftui` |
| UIKit 브리징·Auto Layout·Combine | `axiom-uikit` |
| async/await, actor, `@MainActor`, 동시성 오류 | `axiom-concurrency` |
| Swift 언어·툴체인·비copyable 타입 | `axiom-swift` |
| 저장소·마이그레이션·SwiftData/Core Data/GRDB·직렬화 | `axiom-data` |
| 테스트 작성·flake·Swift Testing vs XCTest | `axiom-testing` |
| 빌드 실패·크래시 로그·시뮬레이터 문제 | `axiom-build` |
| 느린 앱·메모리 증가·배터리·프로파일링 | `axiom-performance` |
| 네트워크·URLSession·소켓 | `axiom-networking` |
| 키체인·서명·자격 증명·프롬프트 인젝션 | `axiom-security` |
| 위젯·Live Activity·Siri·App Intent·인앱 결제 | `axiom-integration` |
| 카메라·사진·오디오·햅틱 | `axiom-media` |
| 위치·지도·지오펜스 | `axiom-location` |
| HealthKit·워크아웃 | `axiom-health` |
| Apple 공식 문서나 컴파일러 진단의 근거 | `axiom-apple-docs` |
| Xcode를 MCP로 제어 | `axiom-xcode-mcp` |
| **코드 리뷰** (diff·PR 검토, 아키텍처 판정) | 변경 성격에 맞는 auditor — SwiftUI 구조/상태 소유권은 `axiom-swiftui`(`skills/swiftui-architecture-auditor.md`), 접근성은 `axiom-accessibility`, 테스트는 `axiom-testing`, 빌드·툴링은 `axiom-build`, UIKit 브리징은 `axiom-uikit` |
| 출시·심사·TestFlight 대응 | `axiom-shipping` |
| 온디바이스 AI·Core ML·MLX·llama.cpp 런타임 선택, 모델 변환·양자화 | `apple-on-device-ai` (Foundation Models/Core ML 선택표 + `references/`) |
| Apple Intelligence 연동 (Foundation Models API, 툴콜링) | `axiom-ai` 우선, 런타임 비교가 필요하면 `apple-on-device-ai` 병행 |
| iPhone Duo 대응 (폴딩·arrangement·reserved region·양쪽 바·카메라) | `apple-iphone-duo` (`references/api-catalog.md`로 API 확인) |

**신규 스킬 주의**: `apple-on-device-ai`와 `apple-iphone-duo`는 외부 벤더 스킬이다. Apple 공식 문서로 확인되지 않은 API(예: Duo의 `isDuo`)는 코드에 쓰기 전에 [Apple Developer 문서](https://developer.apple.com/iphone-duo/prepare/)와 대조한다.

**코드 리뷰 규칙: 리뷰를 시작하면 먼저 리뷰 대상 파일의 성격을 판정하고, 위 표에서 해당하는 `.agents/skills/<skill>/skills/*-auditor.md` 를 **읽은 뒤** 그 절차대로 검토한다. auditor 파일을 로드하지 않은 리뷰는 리뷰로 인정하지 않는다. 리뷰 결과에는 어떤 스킬을 로드했는지 한 줄로 적는다.

프로젝트 전용 검증은 별도 규칙을 따른다.

| 작업 | 검증 스킬 |
|------|-----------|
| 온보딩 흐름 변경 | `verify-onboarding` (드라이브 + 증거) |
| Todo 완료·Undo·Home 목록 변경 | `verify-todo-lifecycle` (드라이브 + 서버 문서 증거) |
| 알림 스케줄·재조정 로직 변경 | `formal-scheduler` (TLA+ 모델 체크) |
| 빌드·테스트·커버리지 게이트 | `local-build` (preflight 포함) |
| 에뮬레이터와 앱 실행 | `local-dev` |
