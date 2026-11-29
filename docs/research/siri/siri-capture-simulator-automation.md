# Siri 캡처: 시뮬레이터 자동화 범위 (2026-11-08)

> 결정 기록 [[siri-fuzzy-capture-decision-2026-11-08]]의 검증 부록. 무엇이 자동으로 증명되고,
> 무엇이 실기기 몫인지 적는다.

## 자동으로 도는 것

| 층 | 명령 | 결과 |
|---|---|---|
| spec 매핑·플랜·요청 조립 | `-only-testing:ParentodoTests/FuzzyTodoCaptureSpecTests` `-only-testing:ParentodoTests/ExactTodoCaptureTests` | 통과 (파서 스위트는 2026-11-09 제거, spec 매핑·정확한 날 스위트로 대체) |
| 실제 스토어 저장 (에뮬레이터) | `-only-testing:ParentodoTests/SiriFuzzyCaptureIntegrationTests` | 1건 통과 |
| 시스템 등록·디스패치 | 수동 1회 확인 (아래 참고) | 통과 |
| 서버 영수증 + 최종 todo 문서 | `-only-testing:ParentodoTests/SiriCaptureServerWriteTests` | 1건 통과 (함수 에뮬레이터 포함) |
| 빌드 메타데이터 | `sirimetadataanalyzer Parentodo.app` | 2 intents (1 tool), findings 0 |

iOS 27.3 런타임(iPhone 17 Pro, `1F9E690C-B57B-4CED-A9F4-1DAEA1C9E849`)에서 위 스위트를 한 번에 돌린 기록은
`Test run with 16 tests in 2 suites passed`다.

## 실행 순서

```bash
cd parentodo-ios && xcodegen generate

# 1) 에뮬레이터 (통합 테스트에 필요)
firebase emulators:start --only auth,firestore,functions --project parentodo-4e4c6 &

# 2) 캡처 + 통합
xcodebuild test -project Parentodo.xcodeproj -scheme Parentodo -testPlan Parentodo \
  -destination 'platform=iOS Simulator,id=1F9E690C-B57B-4CED-A9F4-1DAEA1C9E849' \
  -only-testing:ParentodoTests/FuzzyTodoCaptureSpecTests \
  -only-testing:ParentodoTests/ExactTodoCaptureTests \
  -only-testing:ParentodoTests/SiriFuzzyCaptureIntegrationTests \
  -only-testing:ParentodoTests/SiriCaptureServerWriteTests \
  -parallel-testing-enabled NO PARENTODO_EMULATOR_PORT_OFFSET=0

# 3) 시스템 디스패치 (Shortcuts 앱 구동, 에뮬레이터 불필요)
xcodebuild test -project Parentodo.xcodeproj -scheme ParentodoUITests \
  -destination 'platform=iOS Simulator,id=1F9E690C-B57B-4CED-A9F4-1DAEA1C9E849' \
  -only-testing:ParentodoUITests/SiriCaptureShortcutsUITests
```

## UI 테스트가 하는 일

Shortcuts 앱을 띄우고 첫 실행 온보딩을 닫은 뒤, 라이브러리 루트로 돌아가 `ParenTodo` 앱 항목을 연다.
그 아래에 캡처 단축어(`말로 할 일 추가`)가 있으면 통과다. 항목이 없으면 생성기(`main.button.newshortcut`)를 열어
액션 피커에서 `기간으로 할 일 추가`를 검색해 존재를 확인한다. 실패하면 그 시점의 버튼 목록을 출력한다.

이 층이 증명하는 것은 **iOS가 앱의 인텐트를 등록하고 Shortcuts 표면에 노출한다**까지다.

Shortcuts 앱을 구동하는 XCUITest로 자동화했고 2026-11-08에 통과했다. 이후 그 테스트는 저장소 규칙
(당시 `ForbiddenAPIsTests.uiTestsUseAccessibilityIdentifiersForAppElements`, 지금은 `scripts/verify/check-ios-source-scans.js`의 `UI_TEST_VISIBLE_COPY` 규칙)과 충돌해 제거했다. 규칙은
UI 테스트가 앱 요소를 화면 문구로 찾지 못하게 하는데, Shortcuts는 우리 앱이 아니라 식별자를 넣을 수
없다. 그래서 이 층은 수동 확인으로 남긴다.

## 서버 단계: 누가 최종 todo를 쓰는가

이 경로에서 Cloud Functions는 todo 문서를 쓰지 않는다. 서버는 window를 확정해
`family/{familyId}/customTodoReceipts/{todoId}`에 영수증을 쓰고, 클라이언트 트랜잭션이 그 영수증을 읽어
`family/{familyId}/todos/{todoId}`를 Rules 아래에서 쓴다(`TodoRepositoryOperationTransactions.swift:208-252`,
`functions/src/custom-todos.js:89-128`).

`SiriCaptureServerWriteTests`는 이 체인을 통째로 검증한다. 인텐트를 실행하고, 작업 문서의 상태가
`acknowledged`로 바뀌는 것을 스냅샷 리스너로 기다린 뒤, 영수증과 todo 문서를 둘 다 읽어
`window_start` 다음 달 11일, `window_end` 20일, `precision` `monthPortion`을 확인한다.

전제: `functions/node_modules`가 필요하다. 이 워크트리에서는 저장소 스크립트와 같은 방식으로
메인 체크아웃의 것을 심볼릭 링크했다(`ln -sfn /Users/jpark/parentodoos/functions/node_modules functions/node_modules`).

## 자동화가 닿지 않는 곳

- Siri 음성 인식과 Siri의 앱·도구 선택. 시뮬레이터에 Siri 런타임이 없어 실기기에서 별도 확인해야 한다.
- 실제 발화가 `request`에 전달되는 과정. 입력 문자열을 인텐트가 받는 테스트와 음성 인식 결과의 동일성은 별도 검증이다.
- Apple Intelligence 온디바이스 모델 실행. 시뮬레이터에서 unavailable이라 자동 검증 범위 밖이다.

## UI 자동화의 알려진 취약점

- Shortcuts 앱 문구·식별자는 OS 버전에서 바뀐다. 이 테스트는 `main.button.newshortcut`, `Back`, `Continue`에 의존한다.
- 라이브러리 상태가 실행 사이에 남는다. 그래서 테스트가 먼저 루트로 돌아간다.
- 실패 메시지에 버튼 목록을 붙였으므로, OS가 문구를 바꾸면 로그만 보고 식별자를 갱신할 수 있다.
