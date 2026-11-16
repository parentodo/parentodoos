# Siri fuzzy 일정 캡처: 재검증과 채택 결정

> 문서 분류: 결정 기록(2026-11-08). 선행 조사 [[siri-fuzzy-todo-capture-2026-11]]의 후속 문서다.
> 이 문서는 무엇을 만들었고, 무엇이 증명됐고, 무엇이 아직 아닌지를 기록한다.
> **후속**: 발화 해석 백엔드는 2026-11-09에 손으로 만든 결정론 파서에서 온디바이스 Foundation Models
> 리더로 교체됐다. 아래 §1·§3·§4·§6·§8의 파서 서술은 그 시점의 역사 기록이며, 현재 구현·파일·테스트는 §9를 본다.

## 1. 결론

진입면은 둘, 저장 경로는 하나다.

- **주 진입면 (iOS 17+)**: 고정 구절 App Shortcut + 필수 문자열 파라미터 + 앱 내 결정론 파서.
- **Siri AI 진입면 (iOS 27.3+)**: 같은 파서를 쓰는 `@AppIntent(.tool)` 어댑터.

저장은 양쪽 다 `FamilyDataStore.createCustomTodos(request:)` 한 곳으로 들어간다. iOS의
`DateSelection.resolve`는 입력 미리보기를 만들고, 큐 배출 시 서버 `resolveCustomTodoWindow`가
선택 원본으로 window를 다시 계산해 `customTodoReceipts`에 기록한다. 클라이언트 트랜잭션은 영수증을
사용해 Rules 아래에서 Todo 문서를 쓴다. 서버는 이 새 경로에서 Todo를 직접 쓰지 않는다.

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
| `FuzzyTodoPhrase.swift` (삭제됨, §9 참조) | 발화 → `{title, year, month, portion}`, `CustomTodoCreationRequest` 조립 |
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
- 증명: `FuzzyTodoCaptureTests` 15건이 시뮬레이터에서 통과했다(2026-11-08, iPhone 17 Pro, iOS 26.3). 다음달 중순 → 12월 11~20일, 내년 → 다음 해, 접미어 제거, 주 단위, 영어 mid, 일본어 조사, 조사로 시작하는 제목 보존, 연도 질문, 201자 거부, 인텐트→저장 인계를 포함한다.
- 증명: 에뮬레이터 통합 테스트 1건. 실제 `FamilyDataStore`(모의 런타임 주입 없음)로 인텐트를 실행하고,
  Firestore에 큐된 custom Todo 작업 문서를 다시 읽어 window 11~20일·precision monthPortion·selection mid를 확인했다.
- 증명: 함수 에뮬레이터를 포함한 통합 테스트 1건. 인텐트 실행 → 큐 → 배출 → 서버 영수증(`customTodoReceipts`) →
  클라이언트 트랜잭션이 쓴 todo 문서까지 읽어 window 11~20일과 monthPortion을 확인했다. 서버는 todo를 직접 쓰지 않는다.
- 증명: 같은 실행에서 기존 custom Todo·날짜 선택 회귀 6개 스위트를 포함해 8개 스위트 55건이 통과했다(FamilyDataStoreCreateValidationTests, CustomTodoCreationSubjectPersistenceTests, CustomTodoOptimisticCreateTests, CustomTodoPayloadEquivalenceTests, DateSelectionTests, DateSelectionMonthRangeVerificationTests).
- 미증명: Siri가 어느 인텐트를 고르는지(L3), 앱 이름 없는 요청이 오는지(L4), 실제 발화가 그대로 전달되는지.
  시뮬레이터 런타임이 iOS 26.3뿐이고 Siri AI는 iOS 27.3 기기를 요구한다.

## 7. 남은 위험

- **발화 변형**: Siri가 "다음 달"을 "12월"로 바꾸거나 조사를 떨어뜨리면 파서가 놓친다.
- **콜드 스타트**: 앱이 꺼진 상태에서 인텐트가 뜨면 인증·가족 컨텍스트 로딩이 필요하다. 실패하면 앱을 열라는 안내로 끝난다.
- **영어 발화**: 파서는 한국어 표현만 안다.
- **제목 품질**: 날짜·명령 표현만 제거하므로 "노재 만날거니까"처럼 말한 그대로 남는다.

## 8. 표현 코퍼스 (2026-11-08 추가)

파서 사전은 손으로 고른 토큰이 아니라 표다. `FuzzyTodoVocabulary.swift`에 한국어·일본어·영어
표현을 한 표로 모았고, 파서는 표를 순서대로 훑어 매칭한다. 표에 없는 표현은 추측하지 않고
`unrecognized`로 끝나 Siri가 다시 묻는다.

| 축 | 들어간 표현 (요지) | 넣지 않은 것과 이유 |
|---|---|---|
| 월 | 이번 달/이번달/이달, 다음 달/다음달/담달, 지난 달/지난달/저번 달, 今月/来月/先月, this/next/last month | 다다음달·지지난달·再来月(±2)은 선택 모델이 ±1만 지원해 제외. 넣으면 조용히 한 달 틀린다 |
| 구간 | 초순·상순·초반, 중순·중반, 하순·월말·말경, 上旬·中旬·下旬·月末, early/mid/late/end of/the middle of | 애매한 "중"·"초" 단독은 제외(초=초, 중=중간/중간쯤) |
| 연도 | 올해·금년, 내년, 작년·지난해, 今年/来年/去年, this/next/last year | "내년 12월"이 올해로 저장되던 결함을 이 축이 막는다 |
| 주 | 이번 주/이번주, 다음 주/다음주/담주, 今週/来週, this/next week | 지난 주는 선택 모델에 없어 제외 |
| 숫자 월 | 10월, 2027년 1월, 10月, month names (october ...) | "may"는 조동사와 충돌해 제외 |
| 일본어 조사 | 来月の/来月に, 中旬に/中旬の 처럼 조사를 토큰에 포함 | 조사를 사후에 떼면 "のに歯医者" 같은 제목 오염이 난다 |
| 트랩 | 생일·기념일·매주·매달·매일·주말·휴일, every month, monthly | 날짜가 아니므로 파싱 금지. 표에 없으므로 자연히 걸러진다 |

영어 매칭에는 단어 경계 검사를 넣었다. 없으면 "mid"가 "midnight"에 걸린다. 한국어 조사 제거에도
경계 검사를 넣었다. 없으면 "다음 달 에어컨 청소"가 "어컨 청소"로 저장된다(리뷰가 잡은 실제 결함).

경계 검사는 언어마다 다르다. 라틴 문자는 하이픈도 단어 문자로 본다(그래야 "mid-term"이 걸리지 않는다).
한국어는 토큰 양옆이 공백이나 조사여야 하고, 일본어는 뒤에 한자가 바로 붙으면 토큰으로 보지 않는다
(今年度의 今年 같은 경우). 영어 구간 표현은 뒤에 월 단어가 와야만 인정한다. 그래서
"be late for school next month"는 late가 구간이 되지 않는다.

`FuzzyTodoCapturePlan`은 이제 두 범위를 갖는다. `month(year:month:portion:)`과
`week(thisWeek|nextWeek)`. 주 단위도 같은 저장 경로로 들어가며, window는 `DateSelection.resolve`가
계산한다.

## 9. 후속 변경 (2026-11-09): 온디바이스 모델 해석

이 절이 위 §3·§4·§6·§8의 파서 서술을 대체한다. 손으로 만든 파서는 제거됐다.

- 커밋 `19cc823`(feat(siri): parse capture requests with the on-device model)이 발화 해석을 온디바이스
  Foundation Models로 옮겼다. `@Generable struct FuzzyTodoModelReading`(`Sources/App/FuzzyTodoModelReader.swift`)이
  `title`·`kind`·`monthOffset`·`month`·`year`·`portion`·`weekOffset`·`question`·`intent`를 채우고,
  `TodoCaptureSpec`을 거쳐 `TodoCaptureSpecMapping.plan(...)`이 `FuzzyTodoCapturePlan`을 만든다.
- 커밋 `17946d0`(refactor(siri): remove the phrase parser)이 파서와 그 테스트를 삭제했다:
  `FuzzyTodoPhrase.swift`, `FuzzyTodoPhraseBarePortion.swift`, `FuzzyTodoTokenBoundary.swift`,
  `FuzzyTodoVocabulary.swift`, `FuzzyTodoBarePortionTests.swift`, `FuzzyTodoCaptureTests.swift`,
  `FuzzyTodoYearPhraseTests.swift`.
- 월 offset·구간·주의 선택 값 검증은 이제 `TodoCaptureSpecMapping.scope(from:weekOffset:)`이 코드로 갖는다.
  모델은 날짜를 계산하지 않고 낱말만 보고하며, 연도가 없으면 `question`으로 되묻는다. 모델을 못 쓰는
  환경에서는 `FuzzyTodoCaptureAvailability`가 사유를 판정하고 `SiriDialog`가 현지어 안내로 답한다.

현재 파일 역할은 다음과 같다.

| 파일 | 역할 |
|---|---|
| `parentodo-ios/Parentodo/Sources/App/FuzzyTodoModelReader.swift` | 온디바이스 모델로 발화 → `TodoCaptureSpec`, 사용 가능 여부 판정 |
| `parentodo-ios/Parentodo/Sources/Models/FuzzyTodoCaptureSpec.swift` | spec → `FuzzyTodoCapturePlan` 매핑과 연도 결정 |
| `parentodo-ios/Parentodo/Sources/Models/FuzzyTodoCapturePlan.swift` | 해석 결과(제목 + month/week 범위) |
| `parentodo-ios/Parentodo/Sources/Models/FuzzyTodoCaptureRequest.swift` | plan → `CustomTodoCreationRequest` 조립 |
| `parentodo-ios/Parentodo/Sources/App/CaptureFuzzyTodoIntent.swift` | 공통 캡처 흐름, iOS 17+ 인텐트, iOS 27.3 `.tool` 어댑터 |
| `parentodo-ios/Parentodo/Sources/App/CaptureExactTodoToolIntent.swift` | 정확한 날짜용 `.tool` 어댑터 |
| `parentodo-ios/Parentodo/Sources/App/SiriDialog.swift` | `Siri.strings` 대화표와 Siri 언어 판정 |
| `parentodo-ios/Parentodo/Sources/App/ParentodoAppShortcuts.swift` | 고정 구절 App Shortcut |
| `parentodo-ios/Parentodo/Sources/App/ParentodoApp.swift` | 앱 시작 시 스토어를 캡처 런타임에 등록 |

현재 자동 테스트 스위트는 다음과 같다.

| 층 | 스위트 |
|---|---|
| spec 매핑 | `FuzzyTodoCaptureSpecTests`의 `TodoCaptureSpecMappingTests` |
| 정확한 날 도구 | `ExactTodoCaptureTests`의 `ExactDayTests` |
| 실제 스토어 저장 (에뮬레이터) | `SiriFuzzyCaptureIntegrationTests` |
| 서버 영수증 + todo 문서 | `SiriCaptureServerWriteTests` |

평가 세트는 [[research/siri/siri-capture-eval-2026-11-09]]에, 게이트 스크립트는
`scripts/tools/validate-siri-artifact.js`·`scripts/verify/check-siri-dialogs.js`에 있다.

`validate-siri-artifact.js`는 앱의 `DTXcode`가 2700 미만이면 번들 해시를 계산하고 식별자를 확인한 뒤
Siri 산출물 검사를 건너뛰고 `skipped` 사유를 출력한다. 이 결과를 Siri 메타데이터·서명·도구
검증 통과로 해석하면 안 된다. Xcode 27 이상 산출물에는 해당 검사들을 적용한다.
