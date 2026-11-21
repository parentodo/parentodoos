# Parentodo iOS

육아 할 일 관리 앱의 iOS 클라이언트. Firebase 프로젝트 ID `parentodo-4e4c6`. 소스 레이어 규칙은 `Parentodo/Sources/AGENTS.md`, 테스트 작성 규칙은 `ParentodoTests/AGENTS.md`.

## 빌드·실행·배포

- 표준 검증은 루트 `./scripts/local-build.sh`, 에뮬레이터 연결 실행은 `./scripts/local-dev.sh`, 지정 테스트는 `scripts/build/xcodebuild-test.sh`만 쓴다. `xcodebuild`를 직접 부르지 않는다(DerivedData·시뮬레이터 경로는 `scripts/build/build-paths.sh`와 빌드 슬롯이 정한다).
- 파일·레이어 디렉토리를 추가하면 `cd parentodo-ios && xcodegen generate`를 다시 실행한다(`project.yml` → `.xcodeproj`).
- 빌드마다 `[Arch] Enforce Layer Boundaries (SwiftSyntax)`와 `[Lint] SwiftLint`(strict)가 돈다. 실패 메시지의 `[ARCH:RULE_ID]`/`[LINT:RULE_NAME]`과 fix를 따르고 우회하지 않는다. 규칙 수정 위치: 스키마 `ArchitectureRules/Sources/architecture-check/LayerRule.swift`, 레이어별 적용 `LayerConfig+Presentation.swift`/`LayerConfig+Data.swift`, 술어 `Rules/*Rules.swift`.
- 배포는 명시적 지시가 있을 때만 한다. `dev/build` → 루트 `./scripts/release/tf-deploy.sh`(앱·Functions 검증 후 Firebase dev + TestFlight dev), `prod/build` → `bundle exec fastlane release`. `local-build.sh`는 원격 배포를 하지 않는다. 설정·인증서·`.env` → [`docs/policies/operations/ios-distribution-pipeline.md`](../docs/policies/operations/ios-distribution-pipeline.md).

## Firestore

- Named DB(`parentodo-dev`/`parentodo-prod`). collectionGroup 쿼리에서 여러 필드 조건·필터·정렬을 조합하면 컴포짓 인덱스가 필요하다 → [`docs/policies/architecture/software-architecture.md`](../docs/policies/architecture/software-architecture.md).

## 통합 테스트 네이밍 컨벤션

`scripts/build/lib/test-passes.sh`가 Unit/Integration/UI 세 pass를 따로 돌리고, integration suite를 이름으로 찾는다. 아래를 어기면 `local-build.sh`가 시작 시 실패한다. 어긴 파일이 unit pass에 섞이면 Firestore singleton 공유 → MainActor 데드락 → 300초 timeout이 재발한다.

1. 모든 integration test는 `ParentodoTests/Integration/` 하위에 둔다.
2. 테스트 함수가 있는 파일의 최상위 선언은 `struct <이름>Tests` 또는 `class <이름>Tests`(접미사 `Test`도 허용)다. 없으면 suite 타입을 만들고 테스트를 그 안으로 옮긴다.
3. `Integration/` 밖의 테스트 파일은 `EmulatorSetup`, `useEmulator(` 등 emulator helper를 참조하지 않는다. 필요하면 mock Repository로 대체한다.

예외: `XCTestObservation`을 채택한 인프라 파일(예: `FirestoreShutdownObserver.swift`)은 이름 규칙에서 빠진다. 셧다운 지연을 fatal로 보려면 `PARENTODO_STRICT_FIRESTORE_SHUTDOWN=1`을 설정한다.

## UI Auth/Onboarding 테스트 전제 (`ParentodoUITests`)

- 테스트 코드는 launch 전에 emulator Auth/Firestore를 reset하고 `test@test.com / test1234` 계정을 seed한다. 수동 Auth seed를 전제로 두지 않는다.
- 시뮬레이터의 Unit, Integration, UI Auth pass는 `CODE_SIGN_IDENTITY=-`로 ad-hoc 서명한다. `DEVELOPMENT_TEAM`이나 Apple Development 인증서는 필요 없다. `CODE_SIGNING_ALLOWED=NO`는 Firebase Auth Keychain 접근 오류를 만들므로 쓰지 않는다.
- UI pass 직전 `xcrun simctl keychain <device> reset`을 best-effort로 실행한다. app launch의 `--resetAuth`는 앱 내부 sign-out일 뿐 손상된 simulator Keychain을 복구하지 못한다.
- XCUITest/AXe 조작은 label/좌표가 아니라 `accessibilityIdentifier`를 사용한다. AXe가 빈 tree를 반환하면 XCUITest `debugDescription`으로 앱 tree를 교차검증한다.

## 디자인

- Figma: https://www.figma.com/design/kl944gKRmxe30KATkLOQKy/2pac?node-id=1-3873
