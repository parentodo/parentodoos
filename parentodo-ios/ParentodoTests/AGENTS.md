# Parentodo iOS Tests

iOS 테스트 타깃. 부모 `parentodo-ios/AGENTS.md`의 테스트 분리 규칙을 따른다.

## 구조

- 루트의 `*Tests.swift`: unit tests. Firebase emulator helper를 직접 참조하지 않는다.
- `Integration/`: Auth/Firestore emulator 기반 integration tests와 관련 helper.
- `RenderTests/`: SwiftUI 렌더/스냅샷성 검증. 테스트 전용 helper는 여기에 둔다.
- `Mocks/`: unit test용 Repository/서비스 mock.

## Integration 규칙

- 모든 integration test suite는 `Integration/` 아래에 둔다.
- 최상위 suite 이름은 `struct <Name>Tests` 또는 `class <Name>Tests` 형태로 끝낸다.
- `XCTestObservation` 같은 인프라 파일은 suite naming 예외지만 테스트 케이스를 숨기지 않는다.
- `Integration/` 밖의 unit test는 `EmulatorSetup`, `useEmulator(` 등 emulator helper를 참조하지 않는다.
- Integration pass는 `-parallel-testing-enabled NO`가 필수다.

## 테스트 작성

- Firestore 데이터는 테스트별 고유 id를 사용한다. 공유 데이터 삭제(`clearFirestore`)에 기대지 않는다.
- 기존 Firestore 구조를 모른 채 `setData(merge: true)`로 덮어쓰지 않는다.
- MainActor/Firebase 데드락을 피하려면 unit/integration/UI pass 분리를 보존한다.
- UI auth 테스트는 emulator Auth/Firestore reset, `test@test.com / test1234` seed, simulator Keychain reset 전제를 유지한다.
- XCUITest는 좌표 대신 `accessibilityIdentifier`를 사용한다.

- Test 파일 하나는 400줄이 상한이다(modularity rule `swift-tests`, UI는 `swift-uitests`). 새 suite 는 기존 파일을 늘리지 말고 새 파일로 만들고 `cd parentodo-ios && xcodegen generate` 로 타깃에 넣는다. 닫기 전에 `node scripts/verify/check-modularity.js` 가 exit 0 인지 확인한다.

- 기존 test 함수의 이름을 바꾸거나 지우지 않는다. preflight check 19(`check-split-equivalence.js`)가 base 에 있던 test 함수가 head 에 없으면 실패하므로 rename 은 "dropped test" 로 읽힌다. 이름과 동작이 어긋나면 이름을 고치지 말고 보고서에 적는다.

## 검증

- 표준 전체 검증은 루트에서 `./scripts/local-build.sh`.
- 대상 Node 검증 스크립트가 아니라 iOS 테스트를 직접 실행해야 한다면 emulator를 먼저 띄우고, integration suite routing을 명시한다.
- emulator 연결 실패(`127.0.0.1:8080`, `-1004`)는 코드 실패가 아니라 환경 blocked로 보고한다.
