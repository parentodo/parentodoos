# Siri 캡처: 시뮬레이터 자동화 범위 (2026-11-08)

> 결정 기록 [[siri-fuzzy-capture-decision-2026-11-08]]의 검증 부록. 무엇이 자동으로 증명되고,
> 무엇이 실기기 몫인지 적는다.

## 자동으로 도는 것

| 층 | 명령 | 결과 |
|---|---|---|
| 파서·플랜·요청 조립 | `-only-testing:ParentodoTests/FuzzyTodoCaptureTests` | 15건 통과 |
| 실제 스토어 저장 (에뮬레이터) | `-only-testing:ParentodoTests/SiriFuzzyCaptureIntegrationTests` | 1건 통과 |
| 시스템 등록·디스패치 | `-only-testing:ParentodoUITests/SiriCaptureShortcutsUITests` | 통과 |
| 빌드 메타데이터 | `sirimetadataanalyzer Parentodo.app` | 2 intents (1 tool), findings 0 |

iOS 27.3 런타임(iPhone 17 Pro, `1F9E690C-B57B-4CED-A9F4-1DAEA1C9E849`)에서 위 스위트를 한 번에 돌린 기록은
`Test run with 16 tests in 2 suites passed`다.

## 실행 순서

```bash
cd parentodo-ios && xcodegen generate

# 1) 에뮬레이터 (통합 테스트에 필요)
firebase emulators:start --only auth,firestore --project parentodo-4e4c6 &

# 2) 캡처 + 통합
xcodebuild test -project Parentodo.xcodeproj -scheme Parentodo -testPlan Parentodo \
  -destination 'platform=iOS Simulator,id=1F9E690C-B57B-4CED-A9F4-1DAEA1C9E849' \
  -only-testing:ParentodoTests/FuzzyTodoCaptureTests \
  -only-testing:ParentodoTests/SiriFuzzyCaptureIntegrationTests \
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

## 자동화가 닿지 않는 곳

- Siri 음성 인식과 앱·도구 선택. 시뮬레이터에 Siri 런타임이 없다.
- Apple Intelligence 온디바이스 모델(Foundation Models). 시뮬레이터에서 unavailable이라 모델 기반 추출기도 여기서 검증 불가.
- 서버가 최종 todo 문서를 쓰는 단계. 에뮬레이터에 Cloud Functions를 함께 띄우면 가능하지만 이번 범위에는 넣지 않았다.

## UI 자동화의 알려진 취약점

- Shortcuts 앱 문구·식별자는 OS 버전에서 바뀐다. 이 테스트는 `main.button.newshortcut`, `Back`, `Continue`에 의존한다.
- 라이브러리 상태가 실행 사이에 남는다. 그래서 테스트가 먼저 루트로 돌아간다.
- 실패 메시지에 버튼 목록을 붙였으므로, OS가 문구를 바꾸면 로그만 보고 식별자를 갱신할 수 있다.
