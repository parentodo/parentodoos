# Parentodo iOS Tests

iOS 테스트 타깃. integration 배치·이름 규칙은 부모 `parentodo-ios/AGENTS.md`의 "통합 테스트 네이밍 컨벤션"을 따른다.

## 구조

- 루트의 `*Tests.swift`: unit tests.
- `Integration/`: Auth/Firestore emulator 기반 integration tests와 관련 helper.
- `RenderTests/`: SwiftUI 렌더/스냅샷성 검증. 테스트 전용 helper는 여기에 둔다.
- `Mocks/`: unit test용 Repository/서비스 mock.

## 테스트 작성

- Firestore 데이터는 테스트별 고유 id를 사용한다. 공유 데이터 삭제(`clearFirestore`)에 기대지 않는다.
- 기존 Firestore 구조를 모른 채 `setData(merge: true)`로 덮어쓰지 않는다.
- batch update 테스트는 materialized Todo가 유효하도록 `window_start`와 `window_end`를 함께 갱신한다. 입력 차단 테스트는 persistence 시작 전(preflight) reject를 선호한다.
- `XCTestObservation` 인프라 파일은 이름 규칙 예외지만 테스트 케이스를 숨기지 않는다.
- 새 suite는 기존 파일을 늘리지 말고 새 파일로 만든다(파일당 400줄 상한, `node scripts/verify/check-modularity.js`). 만든 뒤 `cd parentodo-ios && xcodegen generate`로 타깃에 넣는다.
- 기존 test 함수의 이름을 바꾸거나 지우지 않는다. preflight `check_split_equivalence`가 rename을 "dropped test"로 거부한다. 이름과 동작이 어긋나면 이름을 고치지 말고 보고서에 적는다.

## 검증

- 표준 전체 검증은 루트에서 `./scripts/local-build.sh`.
- iOS 테스트를 직접 돌려야 하면 `scripts/build/xcodebuild-test.sh`를 쓰고, emulator를 먼저 띄우고, integration suite routing을 명시한다.
- emulator 연결 실패(`127.0.0.1:8080`, `-1004`)는 코드 실패가 아니라 환경 blocked로 보고한다.
