# Siri fuzzy 일정 캡처: 재검증과 채택 결정

> 문서 분류: 결정 기록(2026-11-08). 선행 조사 [[siri-fuzzy-todo-capture-2026-11]]의 후속 문서다.
> 이 문서는 무엇을 만들었고, 무엇이 증명됐고, 무엇이 아직 아닌지를 기록한다.

## 1. 결론

진입면은 둘, 저장 경로는 하나다.

- **주 진입면 (iOS 17+)**: 고정 구절 App Shortcut + 필수 문자열 파라미터 + 앱 내 결정론 파서.
- **Siri AI 진입면 (iOS 27.3+)**: 같은 파서를 쓰는 `@AppIntent(.tool)` 어댑터.

저장은 양쪽 다 `FamilyDataStore.createCustomTodos(request:)` 한 곳으로 들어간다. window는
`DateSelection.resolve`가 계산하므로 화면 미리보기와 서버 재계산이 같은 규칙을 쓴다.

| 후보 | 요구 충족 | 실행 가능 버전 | 판정 |
|---|---|---|---|
| V-A 표준 `.reminders.createReminder`만 | 부분 (구간 소실, `dueDate` 단일 값) | iOS 27 스키마 | 탈락: fuzzy 계약을 깬다 |
| V-B ToolIntent + `GenerableEntity` | 충족 | iOS 27.3 전용 | 부분 채택: `.tool` 어댑터만 먼저 |
| V-C V-B + `Skills.skillsbundle` | 충족 | iOS 27.3 + 베타 | 탈락: Apple이 결정론 미보장을 명시 |
| V-D 고정 구절 + 결정론 파서 | 충족 | iOS 17+ | **주 진입면** |

`.tool` 어댑터를 넣은 이유는 추측이 아니다. 빌드 산출물을 Xcode 27.3의 `sirimetadataanalyzer`로
검사했을 때 `.tool` trait이 없으면 아래 진단이 나왔다.

```
Parentodo.app — 1 intent (0 tools), 0 entities
  info  SMA109  The app has 1 intents but none is a tool, so Siri can't call any of them.
```

Apple 도구가 "Siri가 호출할 수 없다"고 직접 말하는 상태를 남길 수는 없다. 같은 어댑터를 넣은 뒤
검사 결과는 `2 intents (1 tool), 0 entities — No findings`가 됐다.

## 2. 재검증 (독립 조사, 2026-11-08)

선행 조사의 계약 주장을 별도 에이전트가 Apple 1차 문서로 다시 확인했다.

| 주장 | 판정 | 근거 | 앱에 대한 함의 |
|---|---|---|---|
| `ToolIntent`·`GenerableEntity`는 iOS 27.3 SDK·런타임 전용 | 확인 | https://developer.apple.com/documentation/appintents/toolintent.md, https://developer.apple.com/documentation/appintents/generableentity.md | 27.3 이전 배포 타깃에서는 가용성 분기가 필요하다 |
| 백그라운드 커스텀 동작은 앱 이름 언급이 필요 | 확인 | https://developer.apple.com/documentation/appintents/siri-ai-developer-preview.md | 무명 선택을 전제로 설계하지 않는다 |
| 스킬은 결정론을 강제하지 못한다 | 확인 | https://developer.apple.com/documentation/appintents/orchestrating-complex-actions-with-app-skills.md | 순서·해석을 스킬에 맡기지 않는다 |
| 스키마 인텐트의 추가 optional 파라미터는 Shortcuts만 인식 | 확인 | https://developer.apple.com/documentation/appintents/making-actions-and-content-discoverable-by-app-intelligence.md | 스키마에 `portion`을 얹는 설계는 성립하지 않는다 |
| 프리뷰는 개발 서명·내부 TestFlight 전용 | 확인 | https://developer.apple.com/documentation/appintents/siri-ai-developer-preview.md | 스토어 배포판에서는 아직 동작하지 않는다 |
| App Shortcut 구절에는 파라미터를 넣을 수 없다 | 확인 (선행 조사 서술이 과했다) | https://developer.apple.com/documentation/appintents/appshortcutphrasetoken.md | 구절은 고정 문장이다. 발화 전문은 파라미터 되묻기로 받는다 |
| 무명 백그라운드 선택 경로는 문서화되어 있지 않다 | 확인된 제약 | https://developer.apple.com/documentation/appintents/toolintent.md | 자동 선택을 성공 조건으로 두지 않는다 |
| 누락 파라미터는 되물어 채울 수 있다 | 확인 | https://developer.apple.com/documentation/appintents/intentparameter/needsvalueerror(_:).md | 연도를 추측하지 않고 질문으로 해결한다 |

마지막 줄이 주 진입면의 근거다. 구절은 고정이지만, 파라미터가 비면 시스템이 `requestValueDialog`로
값을 요청하고 `perform()`이 그 값으로 다시 실행된다. 그래서 문장 전문을 문자열 파라미터로 받는
경로가 문서화된 동작만으로 성립한다.

## 3. 구현

| 파일 | 역할 |
|---|---|
| `parentodo-ios/Parentodo/Sources/Models/FuzzyTodoPhrase.swift` | 발화 → `{title, year, month, portion}`, `CustomTodoCreationRequest` 조립 |
| `parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift` | 공통 캡처 흐름, iOS 17+ 인텐트, iOS 27.3 `.tool` 어댑터 |
| `parentodo-ios/Parentodo/Sources/App/ParentodoAppShortcuts.swift` | 고정 구절 두 개 |
| `parentodo-ios/Parentodo/Sources/App/ParentodoApp.swift` | 앱 시작 시 스토어를 캡처 런타임에 등록 |
| `parentodo-ios/ParentodoTests/FuzzyTodoCaptureTests.swift` | 구간 보존·연도·접미어·제목 상한 |

파서가 하는 일은 세 가지다.

1. 기간 표현 제거: 상순/초순, 중순, 하순/월말. 뒤따르는 경·쯤·무렵도 함께 걷어낸다.
2. 월·연도 해석: 이번 달·다음 달·지난 달, 숫자 월, 내년·올해·작년, 4자리 연도.
3. 연도 결정: 명시 연도 → 상대 연도 → 상대 월 → 숫자 월이 현재 월 이후면 올해, 아니면 질문.

## 4. arena 결과 반영

채택안을 반대편에서 공격한 독립 검토가 실제 결함 두 건을 찾았고, 둘 다 고쳤다.

- **상대 연도 무시**: "내년 12월 중순"이 올해 12월로 저장됐다. 연도 단어를 토큰으로 처리하기 전에는
  숫자 월이 현재 월 이후라는 이유만으로 올해가 선택됐다. 지금은 `내년`/`올해`/`작년`을 먼저 읽는다.
- **기간 접미어 잔여**: "중순경"에서 `경`이 제목 앞에 남았다. 선행 접미어 목록에 경·쯤·무렵을 넣었다.

반대로 `.tool` 어댑터를 이번 변경에서 빼라는 권고는 받아들이지 않았다. 근거는 위의 `SMA109`다.
그 어댑터가 없으면 Siri AI가 이 앱의 어떤 인텐트도 호출할 수 없다.

## 5. 남은 최대 약점

주 진입면의 성립 조건은 "Siri 값 되묻기에서 사용자가 말한 문장이 그대로 `request`에 들어온다"이다.
이 가정은 이 세션에서 증명할 수 없다. 실기기에서 같은 문장을 10회 말해 원문 로그를 모으는 것이
유일한 판정 방법이다.

## 6. 구현이 증명한 것과 아닌 것

- 증명: 빌드는 성공하고, App Intents 메타데이터에 인텐트 2개(도구 1개)가 실리며, 분석기 findings는 0건이다.
- 증명: `FuzzyTodoCaptureTests` 7건이 시뮬레이터에서 통과했다(2026-11-08, iPhone 17 Pro, iOS 26.3). 다음달 중순 → 12월 11~20일, 내년 → 다음 해, 접미어 제거, 연도 질문, 201자 거부, 인텐트→저장 인계를 포함한다.
- 증명: 기존 custom Todo·날짜 선택 회귀 6개 스위트 39건이 통과했다(FamilyDataStoreCreateValidationTests, CustomTodoCreationSubjectPersistenceTests, CustomTodoOptimisticCreateTests, CustomTodoPayloadEquivalenceTests, DateSelectionTests, DateSelectionMonthRangeVerificationTests).
- 미증명: Siri가 어느 인텐트를 고르는지(L3), 앱 이름 없는 요청이 오는지(L4), 실제 발화가 그대로 전달되는지.
  시뮬레이터 런타임이 iOS 26.3뿐이고 Siri AI는 iOS 27.3 기기를 요구한다.

## 7. 남은 위험

- **발화 변형**: Siri가 "다음 달"을 "12월"로 바꾸거나 조사를 떨어뜨리면 파서가 놓친다.
- **콜드 스타트**: 앱이 꺼진 상태에서 인텐트가 뜨면 인증·가족 컨텍스트 로딩이 필요하다. 실패하면 앱을 열라는 안내로 끝난다.
- **영어 발화**: 파서는 한국어 표현만 안다.
- **제목 품질**: 날짜·명령 표현만 제거하므로 "노재 만날거니까"처럼 말한 그대로 남는다.
