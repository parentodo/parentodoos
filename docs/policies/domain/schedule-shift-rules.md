# 일정 이동 규칙 카탈로그 (schedule-shift rules)

> 문서 분류: 현재 동작 규칙 목록(정책 수집). 기준 코드 `77aa302c`(origin/dev/build, 2026-11-22). 줄 번호는 이 커밋 기준이다. 코드가 바뀌면 줄 번호부터 다시 확인한다.
> 작성: 레인 RC(formal 규칙 카탈로그, 5단계 계획의 1단계). 이 문서는 규칙을 모으기만 한다. 코드·테스트·모델은 바꾸지 않았다.
> 5차 갱신(2026-11-23): 2026-11-22에 소유자가 뒤이어 내린 결정(Custom Todo 단독·연쇄 이동, Q-07 복원 세부, 동기화 Q-A..Q-H, 설계 검토 결정, G36, O-1, O-2, S-6, Q-12 문구, 번들 결정)과 리드 결정을 규칙에 넣었다. 새 규칙은 SR-008, SR-016, SR-054, SR-098, SR-103..SR-107, SR-110..SR-112이다. 이번에 새로 단 코드 경로의 줄 번호는 `a4d0ef25` 기준이다(`77aa302c`와 `functions/src`, iOS Sources, Rules의 차이는 `functions/src/index-todos.js` 한 줄뿐이라 이전 줄 번호도 그대로 맞다). 결정 목록은 "결정됨 (2026-11-22)" 절의 "뒤이은 결정" 묶음에 있다.
> 4차 갱신(2026-11-22): 문서 정리 레인(`docs/ssot-archive`)이 `docs/archive/superseded/2026-11-22/`로 옮긴 문서와, 이 카탈로그를 가리키는 줄로 바꾼 문장을 출처로 삼던 곳을 고쳤다. 규칙의 출처는 코드·테스트로 두고, 기록으로 남길 출처는 보관 경로에 "(보관)"을 붙였다. 보관 문서의 줄 번호는 보관본 기준이다(머리말 두 줄 때문에 원래 줄 + 2). 소유자가 Q-11과 Q-12를 결정했다(SR-029, SR-097).
> 3차 갱신(2026-11-22, 문서 단일 기준 정리): 세 문서 조사(opti·imac·andph)의 MOVE 항목을 규칙에 옮겼다. 새 규칙은 SR-007, SR-028, SR-029, SR-097이고, 새 충돌은 C-11, 새 질문은 Q-11, Q-12다. 낡은 문서 서술과 그 대체 출처는 "낡은 문서 서술 (대체 출처)" 절에 한 줄씩 있다. 줄 번호는 여전히 `77aa302c` 기준이다.
> 2차 갱신(2026-11-22): 소유자가 OPEN QUESTIONS Q-01..Q-09와 Custom Todo 월·연 이동(Q-10)을 결정했다. 결정은 "결정됨 (2026-11-22)" 절과 해당 규칙에 있다. 코드가 결정과 아직 다른 규칙에는 "코드 미반영: <바꿀 것, 코드 경로>"를 단다. 줄 번호는 여전히 `77aa302c` 기준이다.

## 이 문서를 읽는 법

일정 window, 이동(shift: 단독·연쇄), pinned/relative intent, 완료·되돌리기와 `occurred_on`, today와 "과거 일정 금지", anchor, 포함 끝, 날짜 선택, 시간대·달력, Custom Todo와 Guide Todo, 오프라인 큐 배출에 관한 규칙을 한 곳에 모은다. 3단계 trace replay(Node·Swift)와 2단계 TLA+ 모델은 이 목록의 규칙을 기준으로 삼는다.

규칙마다 다음 항목을 둔다.

- **규칙**: 한 문장.
- **예외**: 규칙이 적용되지 않는 경우.
- **결정**, **코드 미반영**: 소유자 결정(2026-11-22)이 있는 규칙에만 둔다. 코드 미반영은 결정과 코드가 다른 점과 바꿀 코드 경로다.
- **판단 필요**: 문서와 코드가 다르고 소유자 결정이 없는 규칙에 둔다. 규칙 문장은 지금 코드 동작이고, 질문은 OPEN QUESTIONS에 있다.
- **세부**, **관련 기록**, **낡은 서술**: 규칙을 더 풀어 쓴 줄, 확인하지 못한 관련 기록, 낡은 문서 서술(S-xx) 안내다.
- **출처**: 문서 경로, 코드 `경로:줄`, 테스트 이름(`파일` › 이름).
- **TLA 모델**: `FuzzyDateScheduler.tla`이 이 규칙을 담는지. yes, no, wrong(담지만 코드와 다르다) 중 하나.
- **Node 테스트**, **Swift 테스트**: 규칙을 고정하는 테스트가 있는지와 그 이름.
- **trace replay**: 3단계 replay에서 다룰 계획인지. planned 또는 out of scope(사유).

판정 기준:

- 동작 계약 문서(`docs/adr/**`, `docs/policies/domain/**`의 계약 문서, 소유자 규칙)와 코드가 다르면 문서가 이긴다. 다른 점은 코드의 결함 후보로 적는다.
- 구현 설명 문서(`docs/architecture/**`, `fuzzy-date-algorithm.md` 같은 "현재 구현 참조")와 코드가 다르면 코드가 이긴다. 다른 점은 문서 갱신 대상으로 적는다.
- `docs/data-model-decisions.md`는 원본 결정 로그다. `docs/AGENTS.md`는 이 파일을 역사 기록으로 두고 현재 기준을 코드와 `policies/domain/`으로 정한다. 그래서 이 파일과 코드가 다르면 기본은 코드가 이기고, 제품 판단이 필요한 차이는 OPEN QUESTION으로 올린다.

공유 trace 계약(레인 공통 브리프의 "Shared contract")과 실제 코드가 다른 점은 맨 아래 "trace 계약과 코드의 차이"에 모았다. replay 레인은 그 절을 먼저 본다.

## A. 날짜 표현, 달력, 시간대

### SR-001 날짜는 엄격한 그레고리력 civil date 문자열이다

- **규칙**: window, pinned intent, `occurred_on`, anchor 날짜는 모두 `YYYY-MM-DD` 문자열이며, 파싱한 날짜를 다시 포맷했을 때 같은 문자열이어야 유효하다.
- **예외**: Member `birth_date` Timestamp는 호환용으로 남아 있다(SR-021). `completed_at`은 Timestamp이며 일정 계산에 쓰지 않는다.
- **출처**: `docs/data-model-decisions.md` §2.1(pinned start/end는 String), `functions/src/lifecycle-dates.js:23`(`isStrictCivilDate`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:18`(`CivilDatePolicy`), `functions/src/lifecycle-shift.js:204`(이동 전 저장 window 검사).
- **TLA 모델**: no. 날짜를 정수 일 번호로 둔다.
- **Node 테스트**: yes. `functions/test/lifecycle-selection.test.js` › "invalid today is rejected".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DataModelSchedulePolicyTests.swift` › civilDatePolicyIsStrict, `parentodo-ios/ParentodoTests/TodoRepositoryCivilMappingTests.swift` › legacyTimestampWindowsAreRejected.
- **trace replay**: planned. 어댑터가 일 번호와 civil date를 오가는 지점이다.

### SR-002 일정 산술은 그레고리력 UTC 달력으로 한다

- **규칙**: 이동 offset 적용, 끝 계산, 이동 재계산은 기기 달력·시간대와 무관하게 그레고리력 UTC civil 달력으로 하고, offset에 `calendar`·`timeZone`을 넣을 수 없다.
- **예외**: 화면 표시는 기기 로캘의 그레고리력 사본을 쓴다(SR-004). Guide 생성 경로의 `ScheduleResolver.resolve`는 기기 시간대를 쓴다(SR-003).
- **출처**: `docs/data-model-decisions.md` §2.1 "Shift 연산자 시맨틱 (3)", `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:19`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:3`, `functions/src/lifecycle-dates.js:249`(`addCalendarComponents`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:145`(`unsupportedTodoSchedulingFields`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "Gregorian component resolution clamps month ends and preserves full relative offsets".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftDeviceZoneTests.swift` › test_pinnedMonthShiftLandsOnTheSameCivilDayInEveryDeviceZone, test_relativeChainShiftWithoutAnAnchorLandsOnTheSameCivilDayInEveryDeviceZone. `parentodo-ios/ParentodoTests/ScheduleShiftDateComponentsValidationTests.swift` › test_chainShiftRejectsNonGregorianDateComponentsBeforeMutation. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_baselineReadsTheAnchorInUTC.
- **trace replay**: planned. 4단계의 무작위 달력·시간대 비교 대상이다.

### SR-003 Guide 생성 window와 이동 재계산은 서로 다른 resolver를 쓴다

- **규칙**: Guide 생성과 상세 표시는 기기 시간대와 규칙 달력을 쓰는 `ScheduleResolver.resolve`로, 이동 재계산은 서버 `resolveWindow`를 따르는 UTC 사본 `ScheduleShiftReplay`로 계산하며, 두 resolver를 합치지 않는다.
- **예외**: 없음. 두 결과가 같다는 것은 공유 fixture가 확인한다.
- **출처**: `docs/architecture/ScheduleShiftService.md`(마지막 두 항목), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:11`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:17`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:6`, `functions/src/lifecycle-dates.js:111`, `functions/test/fixtures/guide-window-fixture.json`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/guide-window-fixture.test.js` › "server window matches the iOS creation path".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideWindowFixtureTests.swift` › creationPath, shiftReplay. `parentodo-ios/ParentodoTests/CivilDayZoneConsistencyTests.swift` › guideDistanceUsesRequestedZone.
- **trace replay**: planned(4단계).

### SR-004 비그레고리력 기기에서도 저장과 표시는 그레고리력이다

- **규칙**: 저장 window와 `selection.year/month/day`는 그레고리력이고, 기기 달력이 불기·연호·이슬람력 등이어도 칩·헤더·선택기·목록은 기기 로캘의 그레고리력으로 보여 준다.
- **예외**: 월 이름은 기기 언어로 쓴다.
- **출처**: `docs/adr/0003-non-gregorian-display-calendar.md`, `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:25`(`displayName(in:)`).
- **TLA 모델**: no.
- **Node 테스트**: no(서버는 항상 그레고리력 UTC).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/NewEditNonGregorianCalendarTests.swift` › buddhistWholeMonthSaveSendsGregorianYear. `parentodo-ios/ParentodoTests/GregorianDisplayCalendarTests.swift` › listExactDateIsGregorianOnNonGregorianLocales. `parentodo-ios/ParentodoTests/OnboardingBirthdayCalendarTests.swift` › childBirthdayKeepsItsGregorianDate. `parentodo-ios/ParentodoTests/StatusPeriodDeviceCalendarTests.swift` › periodsMatchStoredGregorianDates.
- **trace replay**: out of scope(표시 규칙. trace는 civil date만 다룬다).

### SR-005 하루 단위 산술은 civil 정오에서 한다

- **규칙**: 기기 시간대에서 날짜를 더할 때는 그날 정오로 옮긴 뒤 더해서, DST로 사라지는 시각 때문에 다음 날로 넘어가지 않게 한다.
- **예외**: UTC 산술(SR-002)에는 DST가 없다.
- **출처**: `~/fuzzy-date-thermo-review-2026-11-15.md` F11(저장소 밖 리뷰 보고서), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:260`(`Calendar.civilNoon(of:)`), `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:85`.
- **TLA 모델**: no.
- **Node 테스트**: no(서버는 UTC 정오 `civilNoon`만 쓴다. `functions/src/lifecycle-dates.js:102`).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/CivilDayArithmeticDSTTests.swift` › tomorrowIsNextCivilDay, guideDayDistanceMovesCivilDate.
- **trace replay**: planned(4단계 시간대 비교).

### SR-006 "today"는 세 곳에서 다르게 정한다

- **규칙**: iOS는 기기 시간대의 오늘 civil date를, 서버 이동 검사는 지금 어디선가 아직 현재인 가장 이른 civil date(UTC−12)를, 서버 Custom Todo 선택 계산은 클라이언트가 보낸 `today`(서버 UTC 날짜 ±2일 안)를 쓴다.
- **예외**: 없음. 아래 CONFLICT C-04를 본다.
- **결정 (2026-11-22, Q-03)**: 이동 요청은 클라이언트의 civil today를 싣는다. 서버는 그 값이 서버 UTC 날짜 ±1일 안일 때만 받고, 그 today로 과거 일정 검사(SR-080)를 한다.
- **코드 미반영**:
  - iOS: 이동 요청에 today가 없다. `TodoScheduleShiftPayload`(`parentodo-ios/Parentodo/Sources/Models/TodoMutationOperation.swift:94`)와 `TodoLifecycleChainShiftRequest`(`parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIMethods.swift:26`)에 보낼 때의 기기 today를 넣어야 한다. 늦게 배출된 이동도 배출 시점 today로 검사해야 하므로(SR-102, Q-09) 큐에 넣을 때가 아니라 보낼 때의 today다.
  - 서버: `functions/src/chain-shift.js:200`이 `earliestCivilToday(now)`(`functions/src/lifecycle-shift.js:152`)를 쓴다. 요청 today를 strict civil date로 확인하고, 서버 UTC 날짜 ±1일 밖이면 거부하고(새 오류 코드를 `functions/src/index-todos.js:81`의 failed-precondition 매핑에 넣는다), 그 today를 `planChainShiftCommit`에 넘겨야 한다. today를 `assertChainShiftRegistration`(`functions/src/chain-shift.js:88`)의 등록 비교에 넣을지, today 없는 구형 요청을 어떻게 받을지는 구현 레인이 정한다.
  - parity: 고치면 `ShiftParityVectorTests+KnownDifferences.swift`(origin/formal/swift-replay)의 `today-ahead` 8개 vector가 같아져야 한다. 그 suite는 같아진 vector를 실패로 보므로 목록에서 함께 지운다.
- **출처**: `docs/data-model-decisions.md` §2.1 "(3) TimeZone"(Phase 1은 기기 시간대), §2.3 Acceptance(`today = Date().civilDateString`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:268`(`isoDateString`은 `.current`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:65`, `functions/src/lifecycle-shift.js:152`(`earliestCivilToday`), `functions/src/chain-shift.js:200`, `functions/src/lifecycle-selection.js:11`.
- **TLA 모델**: no. 모델에 today가 없다.
- **Node 테스트**: yes. `functions/test/shift-past-window.test.js` › "a move ending on the earliest civil date still current somewhere is allowed". `functions/test/lifecycle-selection.test.js` › "invalid today is rejected".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditDayChangeTests.swift` › dayChangeDisablesEarlierArrow.
- **trace replay**: planned. Node 어댑터는 `planChainShiftCommit`의 `today` 인자에 trace의 today를 직접 넘길 수 있다(`functions/src/lifecycle-shift.js:167`). Swift 서비스는 today를 쓰지 않는다(SR-080).

### SR-007 Guide 규칙의 달력은 그레고리력만 받는다

- **규칙**: Guide Todo를 만들 때 `schedule_rule.calendar`가 `.gregorian`이 아니면 iOS 생성 검증이 쓰기 전에 거부한다.
- **예외**: 지금 번들 Guide의 규칙 163개는 모두 `"calendar": "gregorian"`이라 실제로 거부되는 경우는 없다. 음력 Guide(Phase 2 후보)를 넣으려면 이 허용 목록을 넓혀야 한다. 이동 산술은 규칙 달력과 무관하게 그레고리력이다(SR-002).
- **출처**: `docs/data-model-decisions.md` §2.1 "Phase 1 제약"(:222), `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-user-scenarios.md`(보관, :11), `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-review-summary.md`(보관, :11), `parentodo-ios/Parentodo/Sources/Models/TodoCreateMutationValidator.swift:148`.
- **TLA 모델**: no.
- **Node 테스트**: no. `functions/src`에 calendar 검사가 없다(rg "gregorian" 결과 없음).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/FamilyDataStoreCreateValidationTests.swift` › repositoryGuideCreateRejectsUnsupportedScheduleFieldsBeforePersistence(:314의 기대 문구).
- **trace replay**: out of scope(생성 동작).

### SR-008 지원 날짜 범위는 1900-01-01부터 2100-12-31까지다 (결정, 코드 미반영)

- **규칙**: 앱이 받거나 쓰는 모든 civil date(window, pinned intent, `occurred_on`, anchor, 선택의 today)는 1900–2100년 안이어야 한다. 입력에서 검사하고(범위 밖 입력 거부), 계산 결과도 검사한다(이동·재계산 결과가 범위를 벗어나면 거부).
- **예외**: 없음.
- **결정 (2026-11-22, 설계 검토)**: 지원 범위는 1900–2100이고, 입력과 출력 모두에서 어디서나 검사한다. oracle 테스트도 같은 범위를 쓴다.
- **코드 미반영**: `functions/src`와 iOS Sources에 이 범위 검사가 없다(`rg "1900|2100"` 결과 없음). 날짜 검사의 공통 지점인 `isStrictCivilDate`(`functions/src/lifecycle-dates.js:23`)와 `CivilDatePolicy`(`parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:18`)에 범위를 넣고, Rules의 civil date 형식 검사에도 같은 범위를 넣어야 한다. oracle(origin/formal/calendar-oracle) 생성 범위도 이 범위에 맞춘다.
- **출처**: 소유자 결정 2026-11-22(설계 검토, calendar).
- **TLA 모델**: no.
- **Node 테스트**: no(아직 구현 전).
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: planned(어댑터가 범위 밖 날짜를 만들지 않는지 본다).

## B. window 계산

### SR-010 window의 끝은 포함 끝이다

- **규칙**: `window_start`와 `window_end`는 둘 다 기간에 들어가는 날이며, 날짜 성분 duration의 끝은 `start + duration − 1일`이다.
- **예외**: duration이 없으면 하루짜리(`end = start`)다. `start + duration`이 start보다 뒤가 아니면 끝은 start다. ADR 0001 이전에 만든 Guide Todo에는 배타 끝이 남아 있을 수 있다(SR-027).
- **출처**: `docs/adr/0001-guide-window-end-inclusive.md`, `functions/src/lifecycle-dates.js:137`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:82`(`lastCoveredDay`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:22`.
- **TLA 모델**: no. 모델 window는 정수 구간이고 끝 의미(포함·배타)를 구분하지 않는다. duration도 상수다.
- **Node 테스트**: yes. `functions/test/window-inclusive-end.test.js` › "ends on its last covered day"(duration별로 생성되는 테스트), "a Guide window shifted by a delta keeps its inclusive length".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideWindowInclusiveEndTests.swift` › resolverEndsOnLastCoveredDay, replayMatchesResolver.
- **trace replay**: planned. trace의 window는 포함 끝이다.

### SR-011 window는 start ≤ end이며, 어긋난 저장 window는 이동하지 않는다

- **규칙**: 모든 window는 `start ≤ end`이고, 저장된 window가 start > end이면 이동은 고치지 않고 거부한다.
- **예외**: 표시 경로(`ScheduleResolver.resolveWindow`)는 거부하지 않고 캐시 window나 `1970-01-01` fallback과 진단을 돌려준다(SR-096).
- **출처**: `functions/src/lifecycle-shift.js:204`(`invalid_existing_civil_date`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:340`(`validateWindowOrder`), Rules `parentodo-ios/firestore.rules:616`(Custom Todo `start <= end`).
- **TLA 모델**: yes(`WindowWellFormed`). 다만 초기 상태가 늘 올바르므로 저장 window가 어긋난 경우는 탐색하지 않는다.
- **Node 테스트**: yes. `functions/test/window-inclusive-end.test.js` › "a stored start-after-end window is rejected by a".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_soloShiftRejectsStartAfterEndWindowBeforeMutation. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftRejectsStartAfterEndBeforeRepositoryTransaction.
- **trace replay**: planned. seed trace에 start > end인 초기 Todo를 두고 `ok: false`를 기대한다.

### SR-012 Guide duration과 precision

- **규칙**: duration이 없으면 하루(`day`), 월 구간 `early`·`mid`·`late`는 1–10일·11–20일·21일–말일(`monthPortion`), 날짜 성분은 포함 끝 기간이며 precision은 `year` > `month` > `week`(주 성분 또는 정확히 7일) > `period` 순으로 정한다.
- **예외**: Custom Todo의 precision은 선택 종류가 정한다(SR-030).
- **출처**: `functions/src/lifecycle-dates.js:29`(`resolveMonthPortion`), `functions/src/lifecycle-dates.js:90`(`precisionForWindowDuration`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:58`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:194`(`derivePrecision`).
- **TLA 모델**: no. Guide duration은 상수 `<<0, 6, 27>>`이고 Guide window에는 월 구간이 없다(월 구간은 selection pass에만 있다, SR-030).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "calendar components clamp January 31 and preserve leap-day behavior".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleResolverDistanceTests.swift` › sevenDaysIsWeek, tenDaysIsPeriod, portionLateIsMonthPortion. `parentodo-ios/ParentodoTests/ScheduleResolverInvariantTests.swift` › monthPortionLateFebruaryLeap.
- **trace replay**: out of scope. trace에는 규칙과 anchor가 없다.

### SR-013 target 정렬은 base 당일을 포함한 다음 일치일이다

- **규칙**: 규칙에 `target`(일·월, `weekOfMonth`)이 있으면 `anchor + distance` 당일을 포함해 그 뒤 첫 일치일을 시작으로 쓰고, 그 달에 없는 일(31일 등)은 다음 달 1일로, `weekOfMonth`는 월요일 시작 주로 해석한다.
- **예외**: 없음.
- **결정 (2026-11-22, 설계 검토)**: `weekOfMonth` target에서 base 날이 이미 목표 주 안에 있으면 base 날부터 시작한다(위 규칙 문장 그대로). 1주차는 1일이 든 주이며, 그 주가 7일이 안 되어도 1주차다(지금 코드와 같다).
- **코드 미반영**: Node `nextWeekOfMonthStart`(`functions/src/lifecycle-dates.js:69`)는 목표 주의 시작일이 base 날 이후인 첫 달을 찾는다(:75 `start >= baseDate`). 그래서 base 날이 목표 주의 둘째 날 이후이면 다음 달 같은 주차로 넘어간다. base 날이 목표 주 안이면 base 날을 돌려주도록 바꿔야 한다. iOS `alignedStart`(`parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:43`)는 Foundation `nextDate(after:matching:matchingPolicy: .nextTime)`에 맡긴다. 이 레인은 Swift를 실행하지 않았으므로 이 경우의 iOS 결과는 확인하지 못했다. 두 쪽을 같은 fixture(`functions/test/fixtures/guide-window-fixture.json`)로 고정한다. 1주차 해석은 Node `nextWeekOfMonthStart`(:72, `weekOfMonth === 1`이면 1일)가 이미 결정과 같다.
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "영향과 구현 순서" 5, `functions/src/lifecycle-dates.js:48`(`nextMatchingDay`), `functions/src/lifecycle-dates.js:69`(`nextWeekOfMonthStart`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:43`(`alignedStart`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:59`(`firstWeekday = 2`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/guide-window-fixture.test.js` › "server window matches the iOS creation path".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_targetRuleBaselineMatchesTheServer. `parentodo-ios/ParentodoTests/ScheduleResolverResolveTests.swift` › targetWithWeekOfMonth.
- **trace replay**: out of scope(규칙 없음).

### SR-014 월 덧셈은 말일에서 잘린다

- **규칙**: 연·월 성분을 먼저 더하고 일이 그 달에 없으면 말일로 자른 뒤 주(×7)와 일을 더한다(1월 31일 + 1개월 = 2월 28일 또는 29일).
- **예외**: 없음. 같은 offset을 두 번 적용하면 한 번에 두 달을 더한 결과와 다를 수 있다(SR-041).
- **결정 (2026-11-22, 설계 검토)**: 연과 월을 함께 더한 뒤 말일 자르기를 한 번만 한다(single clamp). 이 계약이 이기고, 연을 더해 자르고 다시 월을 더해 자르는 iOS의 이중 자르기는 결함이다. 예: 2024-02-29 + {year: 1, month: 1}은 2025-03-29다(이중 자르기면 03-28).
- **코드 미반영**: Node `addCalendarComponents`(`functions/src/lifecycle-dates.js:249`)와 iOS `ScheduleShiftReplay.addCalendar`(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:37`)는 연·월을 합쳐 한 번 자른다. iOS 이동 경로의 `applyingAsSingleTodoOffset`(`parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:172`)은 Foundation `calendar.date(byAdding:to:)`에 offset 전체를 넘긴다. 설계 검토는 이 경로를 이중 자르기로 보고했다. 이 레인은 Swift를 실행하지 않았다. 이 경로를 `addCalendar`와 같은 한 번 자르기로 바꾸고, 위 예를 Swift 테스트로 고정한다.
- **출처**: `docs/data-model-decisions.md` §2.1 "Shift 연산자 시맨틱", `functions/src/lifecycle-dates.js:249`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:37`(`addCalendar`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:172`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "calendar components clamp January 31 and preserve leap-day behavior".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DataModelSchedulePolicyTests.swift` › dateComponentsClampMonthAndYearBoundaries.
- **trace replay**: out of scope. trace delta는 일 단위다. 4단계 무작위 비교에서 월 offset을 다룬다.

### SR-015 기한 지남은 pending이고 끝이 오늘보다 이전인 Todo다

- **규칙**: `status == pending && window_end < today`(문자열 비교)이면 기한 지남이며, Rescheduling 패널은 이 Todo에 홈 필터를 적용한 목록이다.
- **예외**: done·skipped·archived는 대상이 아니다. anchor 재계산의 영향을 받았다는 이유만으로는 패널에 들어가지 않는다. 홈 필터가 숨긴 Todo는 기한이 지나도 패널에 보이지 않는다.
- **출처**: `docs/data-model-decisions.md` §2.3 "결정", `docs/policies/domain/firestore-data-model-contract.md` "Indexes", `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-user-scenarios.md`(보관, :10), `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-review-summary.md`(보관, :10), `parentodo-ios/Parentodo/Sources/Models/OverduePendingTodoQuery.swift:12`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycle.swift:245`(`rescheduleItems`).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoRepositoryOverdueQueryTests.swift` › queryFiltersStatusAndWindowEndBoundary. `parentodo-ios/ParentodoTests/ScheduleRescheduleViewModelContractTests.swift` › sharedRescheduleDerivationMatchesOverdueQueryContract.
- **trace replay**: out of scope(읽기 쿼리).

### SR-016 번들 Guide 규칙의 target·duration 형식 (결정, 코드 미반영)

- **규칙**: 번들 검증은 다음을 지킨다.
  - `target`에 `month`만 있는 규칙(`{month}`)은 잘못된 규칙이라 번들 검증에서 거부한다.
  - `window_duration`의 주(`weekOfYear`) 성분은 7일로 계산한다.
  - `window_duration`에 `weekOfMonth`를 쓰면 번들 검증에서 거부한다.
  - 2월 29일 입학일 anchor에 연·월 거리를 더할 때도 SR-014의 한 번 자르기를 쓴다.
- **예외**: 없음.
- **결정 (2026-11-22, 번들 빈틈)**: 위 네 가지.
- **코드 미반영**: 이 레인은 번들 검증 코드를 찾지 못했다(`scripts`, `functions/src`에서 Guide 번들 검증 스크립트를 찾지 못함). 지금 Node `alignTarget`(`functions/src/lifecycle-dates.js:80`)은 `month`만 있는 target도 `nextMatchingDay`로 받는다. 구현 레인이 번들 검증 위치를 정하고 이 네 가지를 넣는다. 작성 규칙은 [[policies/domain/guide-authoring]]에 같은 내용을 적었다.
- **출처**: 소유자 결정 2026-11-22(번들 빈틈), `docs/data-model-decisions.md` :3526("Phase 1 제약 (M4)").
- **TLA 모델**: no.
- **Node 테스트**: no(아직 구현 전).
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: out of scope(번들 형식).

## C. anchor

### SR-020 anchor 종류와 출처

- **규칙**: anchor는 `birth_date`·`due_date`(Member의 `birth_civil_date`), `school_entry_date`·`wedding_date`(Guide 구독의 `anchor.date`, 종류가 같을 때만) 넷이다.
- **예외**: 구독 `anchor_backfill == "conflict"`이면 서버는 anchor를 모르는 것으로 본다. iOS `civilNoonAnchor`는 conflict를 보지 않지만, 이동 전에 conflict 구독을 따로 거부한다(SR-022).
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md`, `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:5`, `parentodo-ios/Parentodo/Sources/Models/GuideAnchor.swift:72`, `functions/src/lifecycle-dates.js:152`(`guideAnchorCivilDate`).
- **TLA 모델**: wrong. anchor가 상수 `<<0, 0, 0>>`이고, `AnchorContained`는 "이동 없는 window는 anchor를 포함한다"고 하지만 실제 규칙은 대부분 `distance`로 anchor에서 떨어진 window를 만든다.
- **Node 테스트**: yes. `functions/test/civil-guide-anchor.test.js` › "Guide anchors resolve from the Member's civil birth date or the subscription anchor only".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideCivilAnchorTests.swift` › anchorResolution.
- **trace replay**: out of scope. trace에 anchor가 없다. FM 레인이 anchor를 모델에 넣으면 trace 형식 확장이 필요하다.

### SR-021 anchor는 civil 날짜로 저장한다

- **규칙**: 출생일은 Member `birth_civil_date`(`YYYY-MM-DD`)로, 입학일 anchor는 구독의 `anchor: {kind, date, school_system, entry_year}`로 저장하고, 생성 날짜는 기기 시간대의 그날이다.
- **예외**: 기존 `birth_date` Timestamp는 선택한 날의 UTC 정오로 계속 쓴다.
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "결정(제안)", `parentodo-ios/Parentodo/Sources/Models/GuideAnchor.swift:21`, `parentodo-ios/Parentodo/Sources/Models/GuideAnchor.swift:84`(`MemberBirthDate.fields`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/civil-guide-anchor.test.js` › "F1a: a Seoul birth-date edit recalculates from the civil birth day, not the Timestamp's UTC day".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideCivilAnchorPersistenceTests.swift` › subscriptionDocumentStoresAnchor.
- **trace replay**: out of scope.

### SR-022 anchor를 모르는 Guide Todo는 저장된 window에서 이동한다

- **규칙**: 구독 anchor나 `birth_civil_date`가 없는 Guide Todo는 이동을 거부하지 않고 저장된 window를 요청한 만큼 옮기며 offset은 `relativeOffset`에 더하고, `anchor_backfill: "conflict"` 구독의 Todo만 이동을 거부한다.
- **예외**: 서버 거부 코드는 `guide_anchor_conflict`(`failed-precondition`, `functions/src/index-todos.js:83`)이고, iOS는 이를 `.stale`로 분류한다(SR-083).
- **결정 (2026-11-22, 리드)**: conflict 구독 때문에 거부하는 범위는 Node와 Swift가 같아야 한다(어느 Todo가 거부 대상인지, 연쇄 범위의 한 줄만 conflict여도 전체를 거부하는지).
- **코드 미반영(확인 필요)**: Node는 `anchorConflictTodoIds`(`functions/src/lifecycle-shift.js:92`)로 범위 안 Todo 가운데 conflict 구독의 Todo를 모으고, iOS는 `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:262`에서 거른다. 이 레인은 두 범위를 같은 입력으로 비교하지 않았다. 구현 레인이 parity 테스트로 같은지 확인하고 다르면 맞춘다.
- **낡은 서술**: 다섯 문서가 "anchor를 해석하지 못하면 이동을 거부한다"고 적는다. 대체 출처는 ADR 0002:76과 이 규칙이다(S-01).
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "anchor를 아직 모르는 Todo의 이동", `functions/src/lifecycle-shift.js:92`(`anchorConflictTodoIds`), `functions/src/chain-shift.js:181`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleAnchor.swift:24`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:262`, `functions/test/fixtures/anchored-guide-shift.json`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "ADR 0002: only a backfill conflict subscription refuses a shift, not an anchor that is not known yet". `functions/test/anchored-guide-shift.test.js` › "shift of an anchored Guide Todo".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideShiftUnknownAnchorTests.swift` › chainShift, soloShift, conflictRefused.
- **trace replay**: planned. trace에는 anchor가 없으므로 replay는 전부 이 경로(저장 window + delta)를 탄다.

### SR-023 anchor를 알면 window를 anchor에서 다시 계산한다

- **규칙**: anchor를 알고 저장된 window가 "anchor + 규칙 + 저장 offset" 재계산과 시작일이 같으면, 이동 결과 window는 저장 window + delta가 아니라 `resolveWindow(anchor, rule, 합산 offset)`이다.
- **예외**: 재계산 시작일이 저장 시작일과 다르면(옛 base-month 정렬, civil anchor 이전 데이터) 저장 window에서 옮긴다. 저장 intent가 pinned면 늘 재계산한다(SR-051 bridge).
- **결정 (2026-11-22, G36)**: anchor를 아는 Guide Todo를 월·연으로 옮기면 규칙과 합산 offset으로 다시 계산한다. 그래서 하루짜리 항목은 하루짜리로 남는다(2027-02-28 + 1개월 → 2027-03-28 하루). SR-042의 말일 늘림(03-28–03-31)은 저장 window 경로(anchor를 모를 때)에만 쓴다.
- **코드**: relative 결과는 결정과 같다. Node는 `replayGuideWindow`(`functions/src/lifecycle-shift.js:72`, `resolveWindow` `functions/src/lifecycle-dates.js:111`)로 다시 계산하고, duration이 없으면 끝이 시작과 같다. iOS는 `applyShiftWindow`(`parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:217`)가 같은 재계산을 쓴다. 남는 경로: 결과 intent가 pinned인 이동(soloPinned, 연쇄 안의 pinned 구성원)은 anchor를 알아도 저장 window에 SR-042를 적용한다(`functions/src/lifecycle-shift.js:214`~`215`, `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:231`~`232`). 그래서 하루짜리 pinned 항목은 월 이동에서 늘어난다. pinned 결과에는 합산 offset이 없으므로 G36의 문장이 이 경로를 덮는지는 리드 판단으로 남긴다(후속: M-ANCHOR 레인).
- **출처**: `functions/src/lifecycle-shift.js:83`(`replaysStoredWindow`), `functions/src/lifecycle-shift.js:259`, `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:217`(`applyShiftWindow`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:239`.
- **TLA 모델**: no. 모델에는 규칙 재계산 경로가 없다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: two month shifts keep the summed offset as the source of truth", "pin: month shifts cancel back to the anchor window". `functions/test/civil-guide-anchor.test.js` › "F12: shifting a US kindergarten Todo by one day replays from the subscription anchor".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_twoMonthShiftsReplayTheSummedOffset, test_monthShiftsCancelBackToTheAnchorWindow. `parentodo-ios/ParentodoTests/GuideCivilAnchorTests.swift` › kindergartenShift.
- **trace replay**: out of scope. trace 형식에 anchor·규칙이 없다. 필요하면 FM·NR·SR이 trace에 `anchor`·`rule` 필드를 추가하는 안을 리드에게 올린다.

### SR-024 출생일 변경 재계산은 pending, 규칙 기반, 비pinned Todo만 다룬다

- **규칙**: Member `birth_civil_date`가 바뀌면 그 Member가 anchor 주인인 pending이고 pinned가 아닌 규칙 기반 Todo의 baseline을 다시 계산하며, `relativeOffset`의 Δ는 그대로 다시 적용한다.
- **예외**:
  - done·skipped·archived와 pinned는 건드리지 않는다.
  - `birth_civil_date`가 없거나 그대로면 재계산을 건너뛴다(`birth_date Timestamp`만 바뀐 경우 포함).
  - `is_born`이나 Member `anchors` 목록만 바뀌면 재계산하지 않는다.
  - `birth_civil_date`가 처음 채워지고 `birth_date`가 그대로면 backfill로 보고 재계산하지 않는다(`birth_civil_date_backfilled`).
  - pinned→relative bridge(SR-051) 뒤의 offset은 `{day: N}`이라서, 출생일이 바뀌면 새 baseline에 N일을 더할 뿐 월·구간 의미는 남지 않는다. 월·연 offset은 그 의미를 유지한다(코드 읽기로 확인, 실행하지 않음).
  - 재계산으로 끝이 오늘보다 이전이 되어도 거부하지 않고 Rescheduling 패널이 잡는다.
  - 결정(2026-11-22, 설계 검토): 다시 계산한 pending window가 이미 끝났어도(끝 < 오늘) 그대로 둔다. 기한 지남(SR-015)으로 보이며, 복원(SR-095)과 같다. 지금 코드와 같다(`functions/src/lifecycle.js:47`에는 today 검사가 없다).
  - 결정(2026-11-22, 설계 검토): 재계산은 anchor 격자에서 벗어난 옛 Todo(SR-023 예외의 옛 base-month 정렬 데이터)도 격자 위로 옮긴다. 사용자 offset은 유지한다. 의도한 동작이다.
  - 결정(2026-11-22, 리드, anchor F1 고침): 출생일 변경이 앞선 변경을 대체(supersede)하면 뒤따르는 작업을 만들어 재계산이 마지막 값으로 끝나게 하고, Member 복원 때 civil 날짜(`birth_civil_date`)를 다시 확인한다. 코드 미반영. 구현 위치는 M-ANCHOR 레인이 정한다. 이 레인은 그 코드 경로를 읽지 않았다.
  - 결정(2026-11-22, 리드): 쓰이지 않는 Member `anchors[]` 목록을 더 쓰지 않는다. 코드 미반영: iOS는 출생일을 바꿀 때 `anchors`를 다시 쓰고(`parentodo-ios/Parentodo/Sources/Repositories/FamilyRepository.swift:173`), Member를 만들 때 빈 목록을 쓴다(`parentodo-ios/Parentodo/Sources/Repositories/FamilyCreation.swift:76`). 서버 재계산은 이미 `anchors`를 보지 않는다(위 예외).
  - 재계산을 Activity `.memberAnchorRecalculated`로 남기던 설계(`docs/data-model-decisions.md` :350)는 D-22가 Activity를 없애면서 사라졌다. `functions/src`와 iOS Sources에 이 이름이 없다.
- **출처**: `docs/data-model-decisions.md` §2.2 "결정", "재계산 가시화", `docs/adr/0002-civil-guide-anchor-on-subscription.md` "결정(제안)"(:52), `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary.md`(보관, :102-103), `docs/figma-sync/decisions/D-22-remove-activity-tab.md`, `functions/src/lifecycle.js:47`(`planMemberAnchorRecalculation`), `functions/src/lifecycle-dates.js:183`(`memberAnchorRecalculationGate`), `functions/src/lifecycle-dates.js:194`(backfill), `functions/src/lifecycle-shift.js:252`(bridge).
- **TLA 모델**: wrong. `Resolve` 동작은 intent를 `none`으로 되돌리고 done Todo에도 일어난다. §2.2는 Δ 유지, 종료 상태 불변이다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "member anchor recalculation updates only affected member pending todos". `functions/test/civil-guide-anchor.test.js` › "recalculation runs only on a civil birth-date change".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideCivilAnchorPersistenceTests.swift` › birthDateUpdate.
- **trace replay**: out of scope. trace 계약에 재계산 동작이 없다.

### SR-025 출생 연도가 바뀌면 입학일 anchor도 같은 햇수만큼 옮긴다

- **규칙**: 입학일 anchor는 새 출생 연도와 옛 출생 연도의 차이만큼 연도를 옮기고, 사용자가 고른 입학 연도 보정은 유지한다.
- **예외**: 연도 차이가 0이면 그대로 둔다. conflict 구독은 건너뛴다.
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` 선택지 1, `functions/src/lifecycle-dates.js:198`, `functions/src/lifecycle-dates.js:206`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/civil-guide-anchor.test.js` › "a birth-year change moves a school-entry anchor by the same years and keeps the user's adjustment".
- **Swift 테스트**: no.
- **trace replay**: out of scope.

### SR-026 Guide 업그레이드는 구독 anchor에서 window를 다시 만든다

- **규칙**: Guide 업그레이드는 구독 anchor(또는 `birth_civil_date`)에서 window를 다시 만들고, anchor를 모르는 구독은 대상에서 뺀다.
- **예외**: §2.2의 "pinned와 종료 상태는 불변"을 따른다.
- **결정 (2026-11-22, 설계 검토)**: Guide 업그레이드는 이미 끝난 window(`window_end < today`)의 Todo를 새로 만들지 않는다(SR-029, Q-11과 같다). 다시 계산한 기존 pending Todo의 window가 끝났으면 그대로 둔다(SR-024).
- **코드**: `planCriticalGuideUpgrade`(`functions/src/lifecycle.js:94`)는 기존 활성 Todo의 window를 today 검사 없이 다시 계산하므로, 끝난 window를 그대로 두는 부분은 결정과 같다. 업그레이드가 새 항목의 Todo를 만드는 경로는 이 planner에 없고, 이 레인은 그 경로(`functions/src/guide-upgrade.js` 쪽)를 읽지 않았다. 새 항목의 지난 항목 제외는 코드 미반영으로 두고 구현 레인이 확인한다.
- **관련 결정**: 보관 후 purge로 지워진 Guide Todo의 부활(SR-111), 업그레이드 경로의 검증 대상(SR-112).
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "영향과 구현 순서" 3, `functions/src/lifecycle-dates.js:175`(`subscriptionsWithGuideAnchor`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/civil-guide-anchor.test.js` › "a Guide upgrade regenerates school-entry windows from the subscription anchor", "a Guide upgrade leaves out subscriptions whose anchor is unknown".
- **Swift 테스트**: no.
- **trace replay**: out of scope.

### SR-027 배타 끝으로 만든 Guide Todo는 생성 시 하루 당긴다

- **규칙**: 이동 없는 Guide Todo가 배타 끝(`end == start + duration`)으로 만들어지면 `onTodoCreated` 트리거가 생성 스냅샷의 `updateTime`을 전제 조건으로 걸고 끝을 하루 당긴다.
- **예외**: pinned, 월 구간, 하루짜리, Custom Todo, 이동된 window는 건드리지 않는다. 스냅샷 뒤에 바뀐 문서는 건너뛴다.
- **출처**: `docs/adr/0001-guide-window-end-inclusive.md` "과도기", `functions/src/guide-window-end.js:36`, `functions/src/guide-window-end.js:53`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/guide-window-end.test.js` › "an old client's 8-day Guide week is classified exclusive and fixed to 7 days", "a pinned Guide window is reported and never rewritten, whatever its end".
- **Swift 테스트**: no(서버 트리거).
- **trace replay**: out of scope.

### SR-028 규칙이나 `anchor_offset`이 있는 Todo는 `anchor_ref`가 있어야 한다

- **규칙**: `schedule_rule`이나 `anchor_offset`이 있으면 `anchor_ref`(`owner_member_id`, `kind`)가 있어야 하고, 둘 다 없으면 `shift_intent`는 pinned여야 한다.
- **예외**: Custom Todo는 셋 다 `null`이고 pinned다(SR-070). Guide Todo 문서는 Rules가 `anchor_ref`를 늘 요구한다.
- **출처**: `docs/data-model-decisions.md` §2.1 "스케줄 소스 불변식"(:141-145), §4.2 Rule 2(:2899-2905), `parentodo-ios/firestore.rules:281`(`validTodo`), `parentodo-ios/firestore.rules:347`(`validGuideTodoFields`), `parentodo-ios/Parentodo/Sources/Models/DataModelPolicy+Persistence.swift:83`(`anchorDrivenTodoRequiresAnchorRef`).
- **TLA 모델**: no.
- **Node 테스트**: no(Rules 테스트는 에뮬레이터 스위트 몫이다).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DataModelPolicyTests.swift` › todoPersistenceValidatorCoreInvariants.
- **trace replay**: out of scope(문서 형식).

### SR-029 Guide 추가는 오늘 이전에 끝나는 항목을 만들지 않는다 (결정, 코드 미반영)

- **규칙**: Guide를 추가하면 `window_end < today`인 항목은 Todo로 만들지 않는다(오늘 끝나는 항목은 만든다). 화면의 "지난 항목" 표시와 저장 개수도 같은 기준을 쓴다.
- **예외**: 없음. 화면 문구 `content.assignment.past_items_skipped`("Todos whose dates have already passed will not be added.", `parentodo-ios/Parentodo/Sources/Views/Contents/GuideChildSelectionView.swift:189`), Figma 흐름(`docs/figma-sync/baseline-2026-11-15.md` :195), `docs/data-model-implementation-gap-report.md` MI-09(:338-344)는 이 규칙과 같다.
- **결정 (2026-11-22, Q-11)**: 지난 항목은 만들지 않는다. 기준은 `window_end < today`다. 저장 개수 표시도 이 기준에 맞춘다.
- **코드 미반영**:
  - 생성: `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuides.swift:211`(`guide.items.map`)이 항목 전부를 Todo로 만든다. `window_end < today`인 항목을 빼야 한다. MI-09가 적은 `GuideTodoCreationFilter`는 Sources에 없다.
  - 화면: `parentodo-ios/Parentodo/Sources/Views/Contents/GuideDetailView.swift:90`은 "지난 항목"을 `windowStart < today`로 정하고, 저장 개수(`futureItemCount`, :95, :210)도 그 값을 쓴다. 기준을 `windowEnd < today`로 바꿔 실제로 만드는 개수와 맞춰야 한다.
- **결정 (2026-11-22, 설계 검토)**: 여기서 today는 Guide 추가 작업을 배출할(서버로 보낼) 때의 기기 today다. 큐에 넣을 때의 today가 아니다.
- **결정 (2026-11-22, S-6)**: 모든 항목이 이미 끝나서 Todo를 하나도 만들지 않으면(추가할 때든 늦은 배출 때든) "이 Guide의 항목이 모두 이미 지나서 Todo를 추가하지 않았다"는 안내를 ko·en·ja로 보인다. 늦은 배출이면 다음 실행 때 한 번 보인다(SR-107, Q-H와 같다).
- **결정 (2026-11-22, 리드)**: 새 Guide Todo의 window는 서버가 생성 시점의 현재 civil date로 다시 계산한다. 지난 항목 판정의 today는 위 결정(배출 시점의 기기 today)을 따른다.
- **결정 (리드)** (LC-G1, Guide 설계): Guide 업그레이드(SR-026)는 서버 작업(`functions/src/guide-upgrade.js`)이라 배출 시점의 기기 today가 없다. 업그레이드의 today는 helper 하나 `requestCivilToday(request, now)`로 정한다. 요청에 클라이언트 civil today가 있고 Q-03의 ±1일 안(SR-006)이면 그 값이고, 아니면 서버의 가장 이른 civil today(`earliestCivilToday(now)`, `functions/src/lifecycle-shift.js:152`, UTC−12)다. 코드 미반영: 이 helper는 아직 없다.
- **코드 미반영(추가)**: 배출 시점 today, S-6 안내 문구(Resources의 `content.assignment.past_items_skipped` 옆에 새 키), 서버 재계산은 아직 없다. 이 레인은 Guide 추가의 배출 경로(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuidesOperation+Feature.swift`)를 생성 필터 관점으로만 보았다.
- **현재 코드**: Guide를 추가하면 지난 항목까지 모두 만들고, 그 항목은 기한 지남(SR-015)으로 Rescheduling 패널에 모인다.
- **출처**: 소유자 결정 2026-11-22(Q-11), `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuides.swift:211`, `parentodo-ios/Parentodo/Sources/Views/Contents/GuideDetailView.swift:90`, `parentodo-ios/Parentodo/Sources/Views/Contents/GuideDetailView.swift:206`(`saveGuide`), `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+GuideCreation.swift:6`.
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: out of scope(생성 동작).

## D. 날짜 선택(Custom Todo)

### SR-030 선택 종류별 window

- **규칙**: today는 그날, tomorrow는 다음 날(둘 다 `day`), thisWeek는 주 시작부터 7일, nextWeek는 그 7일 뒤 7일(`week`), month all은 1일–말일(`month`), early·mid·late는 1–10·11–20·21–말일(`monthPortion`), month date는 그날(`day`)이다.
- **예외**: iOS에서 specific date인데 날짜가 없으면 월 전체로 처리한다.
- **출처**: `functions/src/lifecycle-selection.js:21`, `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:71`, `parentodo-ios/Parentodo/Sources/Models/DateSelection+MonthResolution.swift:98`.
- **TLA 모델**: yes(selection pass, 불변식 12–18).
- **Node 테스트**: yes. `functions/test/lifecycle-selection.test.js` › "every selection row resolves to its expected civil window and precision". `functions/test/lifecycle-selection-invariants.test.js` › "month portions are 1-10, 11-20, and 21 to the real month end".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DateSelectionTests.swift` › thisWeekResolvesToWeekPrecision, lateFebruaryHandlesShortMonth.
- **trace replay**: out of scope. trace 계약에 생성 동작이 없다.

### SR-031 주의 시작은 클라이언트 `firstWeekday`다

- **규칙**: 주는 클라이언트 달력의 `firstWeekday`(1=일요일..7=토요일)에 시작하며, thisWeek는 오늘을 포함하는 주, nextWeek는 정확히 7일 뒤다.
- **예외**: 브리핑의 주 범위는 별도 규칙이다(이 문서 범위 밖).
- **출처**: `functions/src/lifecycle-selection.js:53`.
- **TLA 모델**: yes(`SelectionWeekStartNormalised`).
- **Node 테스트**: yes. `functions/test/lifecycle-selection-invariants.test.js` › "every firstWeekday picks the first matching weekday on or before today".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/NewEditNonGregorianCalendarTests.swift` › saveSendsTheSheetCalendarsFirstWeekday.
- **trace replay**: out of scope.

### SR-032 월 칩은 이번 달부터 시작한다

- **규칙**: 월 칩은 이번 달부터 11개월 뒤까지 12개이고, Guide를 고르면 그 Guide의 최대 `windowEnd` 달까지이며, 그 달이 이번 달보다 이전이면 기본 12개월로 돌아간다.
- **예외**: 이번 달 칩의 early·mid 구간이나 지난 날짜도 고를 수 있어서 이미 지난 window가 생길 수 있다.
- **결정 (2026-11-22, Q-01)**: 오늘 이전에 끝나는 구간·날짜는 만들 수 없다(SR-074).
- **코드 미반영**: `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:108`의 이번 달 칩에서 끝이 오늘 이전인 구간과 날짜를 고를 수 없게 해야 한다. 나머지 경로는 SR-074.
- **출처**: `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:108`.
- **TLA 모델**: no.
- **Node 테스트**: no(클라이언트 규칙).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DateSelectionTests.swift` › monthChipsDefaultGenerates12Months, monthChipsIgnoreAGuideRangeThatEndedBeforeThisMonth.
- **trace replay**: out of scope.

### SR-033 Custom Todo의 확정 window는 서버가 정한다

- **규칙**: 서버 `resolveCustomTodoWindow`가 `selection`·`today`·`firstWeekday`로 window를 계산해 7일짜리 영수증(`customTodoReceipts/{todoId}`)에 남기고, 클라이언트는 영수증과 같은 window로만 Todo를 쓴다.
- **예외**: `selection`이 없으면 `invalid_selection`(재시도 없음, Todo는 만들어지지 않음). 클라이언트 미리보기를 같이 보내면 서버 결과와 같아야 한다(`invalid_selection_window`). `dueAt`은 `day` precision에서만 허용한다. 결정(Q-08)으로 늦게 배출된 This Week·Next Week 생성은 서버가 다시 계산하지 않고 고른 주의 미리보기 window를 받는다(SR-073, 코드 미반영).
- **출처**: `docs/policies/domain/fuzzy-date-algorithm.md` "Custom Todo의 서버 window 계산", `docs/policies/domain/firestore-data-model-contract.md` "Custom Todo", `functions/src/custom-todos.js:44`, `functions/src/custom-todos.js:7`(`RECEIPT_TTL_MS`), `functions/src/lifecycle-selection.js:64`.
- **TLA 모델**: no. selection pass는 유효한 입력만 탐색한다.
- **Node 테스트**: yes. `functions/test/custom-todos.test.js` › "selection is required for a custom Todo window". `functions/test/lifecycle-selection.test.js` › "an explicit window that disagrees with the selection is rejected", "a due time is only allowed on a single-day window".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/CustomTodoOptimisticCreateTests.swift` › createQueuesWithoutCallingTheServer. `parentodo-ios/ParentodoTests/Integration/CustomTodoDrainQueueProgressionTests.swift` › usableReceiptSkipsTheResolver.
- **trace replay**: out of scope.

### SR-034 선택의 today는 서버 UTC 날짜 ±2일 안이어야 한다

- **규칙**: `resolveCustomTodoWindow`는 strict civil date인 `today`가 서버 UTC 날짜에서 2일 넘게 떨어지면 `invalid_today`로 거부하고, `firstWeekday`가 1–7 정수가 아니면 `invalid_first_weekday`로 거부한다.
- **예외**: 큐 배출 시 iOS가 today를 다시 맞춘다(SR-073).
- **출처**: `functions/src/lifecycle-selection.js:11`, `functions/src/lifecycle-selection.js:17`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle-selection.test.js` › "invalid today is rejected", "invalid first weekday is rejected".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/CustomTodoWeekDrainTests.swift` › weekDrainTwoDaysLateIsRejected.
- **trace replay**: out of scope.

## E. 이동 공통

### SR-040 이동 offset은 연·월·주·일만 쓴다

- **규칙**: 이동 offset의 성분은 `year`·`month`·`weekOfYear`·`day`뿐이고, 시·분·초, `calendar`, `timeZone`은 거부하며, 저장 키는 `year`·`month`·`week_of_year`·`day`다.
- **예외**: Swift는 `weekOfMonth`도 거부한다. Node는 `weekOfMonth`·`week_of_month`를 받아 7일 단위로 `day`에 접는다(CONFLICT C-07).
- **출처**: `docs/data-model-decisions.md` §2.1 "(2) 허용 필드 제약", `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:137`, `functions/src/lifecycle-shift.js:23`(`addShiftOffsets`), `functions/src/lifecycle-shift.js:133`(`validateChainIntent`), `functions/src/chain-shift.js:51`.
- **TLA 모델**: no. delta는 정수 일이다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift requires exact revision map and rejects caller-authored fields".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftRejectsUnsupportedDateComponents. `parentodo-ios/ParentodoTests/ScheduleShiftDateComponentsValidationTests.swift` › test_chainShiftRejectsTimezoneBearingDateComponentsBeforeMutation.
- **trace replay**: out of scope. trace delta는 일 단위다.

### SR-041 offset은 성분별로 합산하고 한 번에 적용한다

- **규칙**: 기존 offset과 새 delta는 성분별로 더하고, anchor를 아는 Guide Todo는 합산 offset을 baseline에 한 번만 적용하므로 같은 월 이동을 반복해도 드리프트가 없다(1월 31일 + 1개월 + 1개월 = 3월 31일).
- **예외**: anchor를 모르는 Guide Todo(SR-022)와 Custom Todo는 저장 window에 delta를 매번 적용하므로 월 이동을 반복하면 드리프트가 생긴다(1월 31일 → 2월 28일 → 3월 28일). CONFLICT C-02.
- **결정 (2026-11-22, Q-04)**: anchor를 모르는 Guide Todo의 드리프트를 받아들인다. anchor backfill이 끝나면 사라지는 과도기 동작이다. 코드는 이미 결정과 같다. Custom Todo도 시작일은 월 규칙으로 옮기므로(SR-075) 같은 드리프트가 남는다.
- **출처**: `docs/data-model-decisions.md` §2.1 "(1) DateComponents + DateComponents", `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:163`(`addingTodoSchedulingFields`), `functions/src/lifecycle-shift.js:23`, `functions/src/lifecycle-shift.js:213`(저장 window에 적용), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:231`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: a day then a month shift replays the summed components once".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_chainShiftCombinesExistingRelativeOffsetByFieldBeforePersistence. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_dayThenMonthShiftReplaysTheSummedComponentsOnce.
- **trace replay**: planned(일 단위 합산만). 월 드리프트는 4단계에서 다룬다.

### SR-042 포함 끝은 "끝 다음 날"을 옮긴 뒤 하루 뺀다

- **규칙**: 이동한 끝은 `(end + 1일) + offset − 1일`이고, 그 값이 새 시작보다 앞서면 새 시작으로 자른다.
- **예외**: 일 단위 offset에서는 `end + delta`와 같다. 결정(2026-11-22, G36)으로 이 말일 늘림은 저장 window 경로(anchor를 모르는 Guide Todo(SR-022)와 SR-023 예외의 저장 window 경로)에 쓴다. anchor를 아는 Guide Todo의 relative 월·연 이동은 규칙에서 다시 계산하므로 하루짜리 항목은 하루로 남는다(2027-02-28 + 1개월 → 2027-03-28, SR-023). 결과 intent가 pinned인 이동에 이 예외가 닿는지는 리드 판단 대기다(SR-023).
- **출처**: `docs/adr/0001-guide-window-end-inclusive.md` "영향과 구현 순서" 5, `functions/src/lifecycle-dates.js:106`(`shiftInclusiveEnd`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:180`, `functions/test/fixtures/pinned-chain-shift.json`.
- **TLA 모델**: no(일 delta를 양끝에 더하는 것만 담는다. 일 단위에서는 같은 결과다).
- **Node 테스트**: yes. `functions/test/window-inclusive-end.test.js` › "a whole-month window shifted back a month into February ends on February's last day".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPinnedChainEndTests.swift` › test_chainMonthShiftOfPinnedFebruaryCoversAllOfMarch. `parentodo-ios/ParentodoTests/GuideWindowInclusiveEndTests.swift` › monthShiftKeepsMonthEnd.
- **trace replay**: planned.

### SR-043 월 구간 window의 이동

- **규칙**: 월 구간(early·mid·late) Guide window는 연·월 성분을 기준 달에 먼저 더한 뒤 구간을 다시 구하고, 일·주 성분은 양끝에 더한다(2월 late + 1개월 = 3월 21–31일).
- **예외**: anchor 재계산 경로에서만 적용된다. anchor를 모르면 저장 window에 offset을 그대로 적용한다.
- **출처**: `functions/src/lifecycle-dates.js:118`, `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:280`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: a month shift keeps a month-portion window inside its portion".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_monthShiftKeepsAMonthPortionWindowInsideItsPortion.
- **trace replay**: out of scope(anchor 필요).

### SR-044 이동은 `sort_order`와 `precision`을 바꾸지 않는다

- **규칙**: 단독·연쇄 이동은 window와 intent(서버는 `anchor_offset`도)만 바꾸고 `sort_order`와 `precision`은 그대로 둔다.
- **예외**: 서버는 `anchor_offset`을 relative intent의 offset과 같게, pinned면 `null`로 쓴다.
- **출처**: `docs/data-model-decisions.md` §2.1 "sort_order 시맨틱", `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:137`, `functions/src/lifecycle-shift.js:271`, `functions/src/lifecycle-shift.js:273`.
- **TLA 모델**: yes(`sort_order`는 상수).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift drops an existing empty anchor_offset instead of re-committing it".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftSolo_preservesSubscriptionSortOrderAndMovesOnlyTarget.
- **trace replay**: planned. 어댑터가 `sortOrder`도 비교한다.

### SR-045 이동 대상은 pending이어야 한다

- **규칙**: 이동의 시작 Todo는 pending이어야 하며, 서버는 아니면 `target_not_pending`으로 거부한다.
- **예외**: Swift `ScheduleShiftService`에는 이 검사가 없다. `shiftSolo`는 done Todo도 옮기고, `shiftWithChain`은 done 시작 Todo를 빼고 그 뒤의 pending Todo를 옮긴다(코드 읽기로 확인, 실행하지 않음. 발견 B-1).
- **결정 (2026-11-22)**: 단독 이동이든 연쇄 이동이든 시작 Todo가 done(pending이 아님)이면 서버처럼 거부하고 아무것도 옮기지 않는다. iOS를 서버에 맞춘다.
- **코드 미반영**: `shiftSolo`(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:176`)에는 상태 검사가 없다(:185 `guideId` 검사, :187 0일 검사뿐). `shiftWithChain`(같은 파일 :95)은 :111~:113의 `status.isActive` 필터로 done 시작 Todo만 빼고 뒤 Todo를 옮긴다. 두 함수 모두 시작 Todo가 pending이 아니면 `target_not_pending`에 해당하는 오류를 던져야 하고, 거부를 고정하는 Swift·Node 테스트를 넣는다.
- **출처**: `functions/src/chain-shift.js:152`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:111`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:185`.
- **TLA 모델**: wrong. `ShiftSolo`·`ShiftChain`에 상태 조건이 없어 done Todo도 옮긴다.
- **Node 테스트**: no(`target_not_pending`을 고정한 테스트가 없다).
- **Swift 테스트**: no.
- **trace replay**: planned. seed: done Todo를 대상으로 ShiftSolo·ShiftChain → `ok: false`.

### SR-046 이동은 대상 전체의 `updated_at` 전제 조건을 건다

- **규칙**: 이동 요청은 범위 안 모든 Todo의 `updated_at`을 정확히 담아야 하며, 하나라도 다르면 `stale_updated_at`과 충돌 ID를 돌려주고 아무것도 쓰지 않는다.
- **예외**: 시작 Todo가 첫 번째가 아니면 예전 클라이언트의 "전체 목록" 요청도 받는다. 결정(2026-11-22, Q-E)으로 이 예외는 없앤다(코드 미반영, `functions/src/lifecycle-shift.js:118`, `:184`, SR-062).
- **결정 (2026-11-22, Q-B)**: 완료·되돌리기·보관·복원처럼 상태만 바꾸는 쓰기는 전체 revision(`updated_at`)이 아니라 상태 기록(예: `completed_at`)만 비교한다. 그래서 그사이 다른 기기가 window를 옮겼어도 상태 쓰기는 충돌하지 않는다. 이동은 지금처럼 `updated_at`을 비교한다. 자세한 것은 SR-103.
- **출처**: `docs/data-model-decisions.md` §2.8.3, `functions/src/lifecycle-shift.js:183`, `functions/src/lifecycle-shift.js:194`, `functions/src/chain-shift.js:163`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift commit rejects stale updated_at and reports the conflicting ids", "chain shift requires exact revision map and rejects caller-authored fields".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftTransactionFailureRollsBack.
- **trace replay**: out of scope. trace에 `updated_at`이 없다. 어댑터는 매 단계 현재 `updated_at`을 넣어야 한다.

### SR-047 최소 간격 위반은 이동을 막지 않는다

- **규칙**: `min_interval_from_previous` 위반은 어떤 쓰기도 거부하지 않고 읽을 때 파생 배지로만 보인다.
- **예외**: `stale_updated_at` 거부는 유지한다(SR-046). 결정(Q-12)으로 되돌리기는 위반이 생기면 쓰기 전에 확인 dialog를 띄운다. 쓰기를 거부하지는 않는다(SR-097, 코드 미반영).
- **출처**: `docs/data-model-decisions.md` §2.3 "Min-interval 검증 모델 (Round 5)", `docs/policies/domain/firestore-data-model-contract.md` "Rules / Swift 검증 분리".
- **TLA 모델**: yes(`ViolatedNotBlocked`).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift commit permits a min-interval violation while preserving window validation".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_chainShiftAllowsIntervalViolation. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftProceedsDespiteMinIntervalViolation.
- **trace replay**: planned.

## F. 단독 이동(solo)

### SR-050 단독 이동은 대상 하나만 바꾼다

- **규칙**: 단독 이동은 대상 Todo의 window와 intent만 바꾸고 다른 Todo는 그대로 두며, 서버 요청의 revision 목록은 대상 하나여야 한다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 3-pattern ①②, `functions/src/lifecycle-shift.js:109`, `functions/src/lifecycle-shift.js:179`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:176`.
- **TLA 모델**: yes(`SoloScopeExact`). 다만 이 불변식은 동작 식을 그대로 다시 쓴다(모델 오류 M-3).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "selectShiftScope accepts a solo target with later pending Todos".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftSolo_preservesSubscriptionSortOrderAndMovesOnlyTarget.
- **trace replay**: planned.

### SR-051 단독 relative 이동은 기존 relativeOffset에 더한다

- **규칙**: soloRelative는 intent가 none이면 `relativeOffset(Δ)`, `relativeOffset(x)`이면 `relativeOffset(x + Δ)`로 바꾸고, window는 저장 window + Δ다(anchor를 알면 SR-023).
- **예외**: 기존 intent가 pinned면 pin을 버린다. anchor를 모르면 `relativeOffset(Δ)`로 새로 시작하고, anchor를 알면 baseline 시작에서 "pinned 시작 + Δ"까지의 일수를 offset으로 쓴다(pinned bridge). bridge는 시작일만 지킨다. 끝은 baseline 기간에서 다시 나오므로, pin 기간과 baseline 기간이 다르면 끝이 움직인다(예: 9일 pin, 11일 baseline이면 끝이 +2일). Guide가 아닌 Todo는 서버에서 pinned가 된다(SR-067).
- **출처**: `docs/data-model-decisions.md` §2.3 3-pattern ①(CONFLICT C-01), `docs/plans/design/2026-11-14-guide-shift-lane-report.md`(:75), `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary.md`(보관, :91), 커밋 `d0cd4a28`, `functions/src/lifecycle-shift.js:241`, `functions/src/lifecycle-shift.js:252`(bridge), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:202`(`shiftSoloIntent`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:254`.
- **TLA 모델**: wrong. `ShiftSolo` relative가 offset을 Δ로 바꿔 쓴다(브리프의 알려진 오류).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo relative shift accumulates an existing relativeOffset", "solo relative shift discards an existing pinned intent", "pin: relative shift after soloPinned restores the pinned offset into the intent".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_sequentialSoloRelativeShiftsAccumulateIntent. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_relativeShiftAfterPinnedRestoresPinnedOffset.
- **trace replay**: planned.

### SR-052 단독 pinned 이동은 이동한 window에 고정한다

- **규칙**: soloPinned는 window를 Δ만큼 옮기고(끝은 SR-042) intent를 `pinned(새 시작, 새 끝, 현재 precision)`으로 바꾸며, 서버는 `anchor_offset`을 `null`로 쓴다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 3-pattern ②, `functions/src/lifecycle-shift.js:234`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:192`.
- **TLA 모델**: yes.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo shift commits for a non-last Todo and pins a pinned mode target".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditShiftExecutionTests.swift` › soloPinnedShiftPersistsPinnedIntentAndOptimisticWindow.
- **trace replay**: planned.

### SR-053 0일 단독 이동

- **규칙**: iOS는 0일 단독 이동을 만들지 않는다(서비스가 빈 배열을 돌려주면 store가 `ErrorText.shiftModeUnavailable`로 멈추고, 시트는 변경이 없으면 Confirm을 끈다).
- **예외**: 서버 planner는 0일 offset도 받아 intent를 쓴다(none → `relativeOffset(0)`). 연쇄 이동은 Swift에서도 0일을 막지 않는다. CONFLICT C-08.
- **출처**: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:187`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:111`, `functions/src/lifecycle-shift.js:241`.
- **TLA 모델**: no(`Deltas = {1, 7}`).
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditStepAvailabilityTests.swift` › confirmNeedsChange. `parentodo-ios/ParentodoTests/ScheduleEditDatePickerTests.swift` › confirmDateSelectionZeroDelta.
- **trace replay**: planned. seed: delta 0으로 두 구현의 차이를 고정한다.

### SR-054 done Todo의 단독 이동은 거부한다 (결정, 코드 미반영)

- **규칙**: 단독 이동(soloRelative·soloPinned)의 대상이 pending이 아니면 거부하고 아무것도 쓰지 않는다. 연쇄 이동과 같은 규칙이다(SR-045, SR-062).
- **예외**: 없음.
- **결정 (2026-11-22)**: done Todo의 단독 이동은 서버처럼 거부한다. iOS를 맞춘다.
- **코드 미반영**: SR-045의 `shiftSolo` 항목. 서버는 이미 거부한다(`functions/src/chain-shift.js:152`, `target_not_pending`).
- **출처**: 소유자 결정 2026-11-22, `functions/src/chain-shift.js:152`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:176`.
- **TLA 모델**: wrong(M-7).
- **Node 테스트**: no(`target_not_pending`을 고정한 테스트가 없다).
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: planned. seed: done Todo를 대상으로 ShiftSolo → `ok: false`(D-5).

## G. 연쇄 이동(chain)

### SR-060 연쇄 후보는 같은 구독, 같은 Member의 pending Todo다

- **규칙**: 연쇄 후보는 시작 Todo와 `subscription_id`와 `subject_member_id`가 같은 pending Todo이며(iOS는 `guide_id`도 같아야 한다), done·skipped·archived는 옮기지도 않고 연쇄를 끊지도 않는다.
- **예외**: 구독이 없는 Guide Todo는 서버가 `target_not_in_scope`, iOS가 `missingSubscriptionScope`로 거부한다. Custom Todo는 서버에서 자기 하나가 범위가 되고(SR-067), iOS `shiftWithChain`은 빈 배열을 돌려준다.
- **출처**: `docs/data-model-decisions.md` §2.3 "Chain shift 중 done Todo 처리 (M8)", `functions/src/chain-shift.js:154`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:103`.
- **TLA 모델**: wrong. `Scope`가 상태를 보지 않아 done Todo도 옮긴다.
- **Node 테스트**: no. 후보 필터는 `commitChainShift`(Firestore 트랜잭션) 안에 있고, planner 테스트는 이미 거른 목록을 쓴다.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPastTargetTests.swift` › test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows(done Todo 포함). `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_chainScopeExcludesTodosForAnotherSubject.
- **trace replay**: planned. Node 어댑터는 `commitChainShift`의 필터와 `sortChainCandidates`를 직접 재현하거나 `selectShiftScope`에 거른 목록을 넘겨야 한다. 어댑터에 같은 필터를 다시 쓰면 그 필터는 검증되지 않는다는 점을 보고서에 적는다.

### SR-061 연쇄 순서는 (window_start, sort_order, id) 오름차순이다

- **규칙**: 후보는 `window_start` 오름차순(코드포인트), 같으면 `sort_order` 오름차순(없으면 맨 뒤), 같으면 `id` 오름차순(코드포인트, 로캘 비교 아님)으로 정렬하고, `created_at`은 쓰지 않는다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 "정렬 tie-break (후속 결정)", `functions/src/lifecycle-shift.js:57`(`sortChainCandidates`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:270`(`windowStartThenSortOrder`).
- **TLA 모델**: wrong. `AtOrAfter`가 같은 시작일에서 `sort_order`가 더 작은 Todo를 범위에 넣는다. 코드는 넣지 않는다. 주석은 아직 `created_at`이라고 쓴다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain candidates order by sort_order within the same window, not createdAt", "chain candidates sort a missing sort_order last and break ties by id", "pin: chain candidate ties use codepoint id order, not locale collation".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftChainScopeTests.swift` › test_chainShiftUsesSortOrderTieBreakWithinSameWindow, test_chainShiftFallsBackToIDWhenSortOrdersAndWindowMatch. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_chainTiesUseCodepointIDOrder.
- **trace replay**: planned.

### SR-062 연쇄 범위는 시작 Todo와 그 뒤 suffix다

- **규칙**: 연쇄 suffix는 시작 Todo 뒤에 (`window_start`, `sort_order`, `id`) 순서(SR-061)로 오는, 같은 Guide 구독의 pending Todo다. 연쇄 이동은 시작 Todo와 suffix를 같은 delta로 한 번씩 옮긴다. done Todo와 Custom Todo는 그대로 둔다.
- **세부**:
  - 앞의 후보(같은 시작일에 `sort_order`가 더 작은 것 포함)는 그대로 둔다.
  - 과거 window라고 suffix에서 빼지 않는다(SR-066).
  - 구독 ID는 `guide_id + "__" + subject_member_id`라서(`parentodo-ios/firestore.rules:595`) "같은 구독"은 같은 Guide, 같은 Member를 뜻한다. 코드가 `subject_member_id`(`functions/src/chain-shift.js:161`)와 iOS `guide_id`를 따로 보는 것은 같은 조건을 다시 확인하는 것이다.
  - skipped·archived도 옮기지 않는다(SR-060, SR-095).
  - 이 규칙으로 trace 계약의 "그 뒤 모든 todo"는 pending만 뜻한다(D-2).
- **예외**: 요청의 revision 목록이 suffix와 정확히 같아야 한다(부분 범위는 `incomplete_chain_scope`). 시작 Todo가 첫 번째가 아니면 예전 "전체 목록" 요청도 받지만 쓰는 것은 suffix뿐이다.
- **출처**: `docs/data-model-decisions.md` §2.3 "chain 대상 판정", `functions/src/lifecycle-shift.js:115`(`selectShiftScope`), `functions/src/lifecycle-shift.js:179`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:108`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:162`(`isAtOrAfterTarget`).
- **결정 (2026-11-22)**: 시작 Todo가 done이면 서버처럼 거부한다(`target_not_pending`). 뒤 Todo도 옮기지 않는다. iOS를 서버에 맞춘다(SR-045).
- **결정 (2026-11-22, Q-E)**: 서버가 받던 예전 "전체 목록" 요청(아래 예외의 둘째 문장)을 없앤다. 요청 revision 목록은 시작 Todo와 suffix와 정확히 같아야 한다. 코드 미반영: `selectShiftScope`의 `legacyFullScope`(`functions/src/lifecycle-shift.js:118`~`120`)와 `planChainShiftCommit`의 `legacyFullScope`(같은 파일 :184~:191)를 지운다. SR-046도 같다.
- **코드 미반영**: Swift `shiftWithChain`은 시작 Todo가 done이어도 거부하지 않고 그 뒤 pending Todo를 옮긴다(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:111`, SR-045, 발견 B-1). 시작 Todo가 pending이 아니면 아무것도 옮기지 않아야 한다. 서버(`functions/src/chain-shift.js:152`)는 이미 거부한다.
- **TLA 모델**: wrong(SR-061 tie-break, done Todo도 범위에 넣는다 M-7). `ChainScopeExact`는 동작의 범위 식을 그대로 다시 쓴다(M-3).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "selectShiftScope rejects a partial chain scope", "selectShiftScope accepts the full chronological suffix".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftWithChain_usesChronologicalScopeWithinSubscriptionAndPreservesSortOrder. `parentodo-ios/ParentodoTests/ScheduleShiftPastTargetTests.swift` › test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows.
- **trace replay**: planned.

### SR-063 연쇄 구성원의 intent는 세 경우로 정한다

- **규칙**: 시작 Todo를 포함한 각 구성원은 none → `relativeOffset(Δ)`, `relativeOffset(x)` → `relativeOffset(x + Δ)`, `pinned(s, e)` → `pinned(s + Δ, e')`(끝은 SR-042)이며, 시작 Todo에 대해 별도 intent 선택은 없다.
- **예외**: 서버의 Guide 아닌 한 줄 범위는 pinned가 된다(SR-067).
- **출처**: `docs/data-model-decisions.md` §2.3 "패턴 ③ 본인 intent 확정 (Round 5)", `functions/src/lifecycle-shift.js:37`(`shiftedIntentForExisting`), `functions/src/lifecycle-shift.js:246`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:290`(`shiftChainIntent`).
- **TLA 모델**: yes. 다만 `ChainIntentRule`은 `ChainIntent` 식을 그대로 다시 쓴다(M-3).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift keeps a pinned successor pinned and moves its dates", "chain shift accumulates an existing relativeOffset".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_pinnedChainShiftMovesPinnedWindowByDelta, test_chainShiftCombinesExistingRelativeOffsetByFieldBeforePersistence.
- **trace replay**: planned.

### SR-064 pinned 구성원의 window는 이동한 pin이다

- **규칙**: 연쇄 안의 pinned Todo는 pin 시작·끝을 같은 규칙으로 옮기고, window는 이동한 pin과 같다.
- **예외**: 없음.
- **출처**: `docs/adr/0001-guide-window-end-inclusive.md` "영향과 구현 순서" 5, `functions/src/lifecycle-shift.js:43`, `functions/test/fixtures/pinned-chain-shift.json`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:296`.
- **TLA 모델**: yes(일 delta).
- **Node 테스트**: yes. `functions/test/window-inclusive-end.test.js` › "chain shift of a pinned Todo".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPinnedChainEndTests.swift` › test_chainMonthShiftOfPinnedSingleDayClampsToShiftedStart, test_chainDayShiftOfPinnedWeekMovesBothEnds.
- **trace replay**: planned.

### SR-065 서버는 "pinned 연쇄" 요청을 거부한다 (결정, 코드 미반영)

- **결정 (2026-11-22, Q-05)**: "이것만 고정 + 이후 일정도 같이 밀기" 조합은 만들지 않는다. 서버는 `mode: "chain"`에 pinned `chainIntent`가 온 요청을 거부한다.
- **코드 미반영**: 지금 서버는 이 요청을 받고 시작 Todo만 옮긴다(아래 "현재 코드"). `chainShiftRequestFields`(`functions/src/chain-shift.js:45`)에서 `mode == "chain"`이고 `chain_intent.kind == "pinned"`이면 `invalid_chain_intent`(`functions/src/index-todos.js:74`, invalid-argument)로 거부하고, `planChainShiftCommit`(`functions/src/lifecycle-shift.js:210`)에도 같은 검사를 둔다. 거부를 고정하는 Node 테스트를 함께 넣는다.
- **현재 코드**: 서버 planner는 `mode: "chain"`과 pinned `chainIntent`(명시 window)를 받으면 시작 Todo만 그 window로 옮기고, 뒤 Todo는 window를 그대로 둔 채 intent만 현재 window의 pinned로 바꾼다.
- **예외**: iOS는 이 요청을 보내지 않는다. 내구 `scheduleShift` 큐 ABI는 relative offset만 표현한다. 등록 없는 callable 직접 호출에서만 생긴다.
- **출처**: `functions/src/lifecycle-shift.js:210`, `functions/src/lifecycle-shift.js:218`, `functions/src/chain-shift.js:92`(등록된 요청은 `relativeOffset`만 받는다), `docs/data-model-decisions.md` §2.3 "대안과 기각 이유 (Round 5)"(②+체크박스 조합은 표현 불가, §4.1 위임).
- **TLA 모델**: no.
- **Node 테스트**: no(이 경로의 뒤 Todo 결과를 고정한 테스트가 없다).
- **Swift 테스트**: no(도달 불가).
- **trace replay**: out of scope. 계약의 ShiftChain은 delta만 쓴다.

### SR-066 시작 Todo가 과거여도 연쇄는 시작 Todo를 포함한다

- **규칙**: 연쇄 범위를 날짜가 과거인지로 거르지 않으므로, 과거 시작 Todo를 옮기면 그 Todo와 뒤 Todo가 함께 옮겨진다.
- **예외**: 옮긴 결과의 끝이 오늘보다 이전이면 이동 전체를 거부한다(SR-080).
- **출처**: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:108`(주석).
- **TLA 모델**: no(today 없음).
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPastTargetTests.swift` › test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows.
- **trace replay**: planned.

### SR-067 서버에서 Guide가 아닌 한 줄 범위는 pinned가 된다

- **규칙**: 서버 planner의 범위가 한 줄이고 그 Todo에 `guide_id`와 `subscription_id`가 없으면(Custom Todo), mode와 관계없이 결과 intent는 `pinned(새 window)`다.
- **예외**: 없음. iOS `shiftSolo`·`shiftWithChain`은 Custom Todo에 빈 배열을 돌려주고 `shiftCustomTodo`(SR-071)를 쓴다. 이때 끝 날짜 계산은 SR-075를 따라야 한다(코드 미반영).
- **결정 (2026-11-22)**: Custom Todo를 시작 Todo로 한 연쇄 이동은 서버처럼 그 Todo 하나만 pinned 단독 이동으로 옮긴다. iOS를 서버에 맞춘다.
- **코드 미반영**: iOS `applyShiftWithChain`(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:21`)은 `shiftWithChain`이 Custom Todo에 빈 배열을 돌려주면(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:103`) `ErrorText.shiftNotInGuideChain`(:48)으로 멈춘다. Custom Todo이면 `applyCustomShift`(:127)와 같은 pinned 단독 이동으로 보내야 한다. 끝 날짜는 SR-075를 따른다.
- **출처**: `functions/src/lifecycle-shift.js:225`, `functions/src/chain-shift.js:154`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:185`(iOS는 `guideId`가 없으면 빈 배열, CONFLICT C-09).
- **TLA 모델**: no(Custom Todo 없음).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "soloRelative on a custom Todo keeps the pinned intent", "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: n/a(iOS는 이 경로를 쓰지 않는다).
- **trace replay**: planned. 계약의 `kind: "custom"` Todo에 ShiftSolo relative를 주면 Node는 pinned를 쓴다. 계약 규칙(relative에 더한다)과 다르다(D-1).

## H. Custom Todo

### SR-070 Custom Todo의 intent는 늘 window와 같은 pinned다

- **규칙**: Custom Todo는 `guide_id`·`subscription_id`·`schedule_rule`·`anchor_ref`·`anchor_offset`가 `null`이고, `shift_intent`는 `kind == pinned`이며 `start`·`end`·`precision`이 저장 window와 같다.
- **예외**: 없음. Rules가 강제한다.
- **출처**: `docs/policies/domain/firestore-data-model-contract.md` "Rules가 강제하는 항목" 4, `parentodo-ios/firestore.rules:616`(`validCustomTodoScheduleFields`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftCustomTodoPinsManualTodoAndPreservesSortOrder. `parentodo-ios/ParentodoTests/CustomTodoDocumentReadBackTests.swift` › builtDocumentDecodesThroughRepository.
- **trace replay**: planned.

### SR-071 Custom Todo 이동은 시작일을 고르고 같은 일수만큼 끝을 옮긴다

- **규칙**: Custom Todo 이동은 새 시작일을 받아 끝을 같은 일수만큼 옮기고 intent를 새 window의 pinned로 쓰며, 서버에는 그 일수를 `soloPinned`로 보낸다.
- **예외**: 화면의 월·주 단계는 시작일에만 달력 산술을 쓰고 끝은 일수로 옮긴다(SR-075). 저장 전 Custom Todo(아직 큐에 있는 생성)는 옮길 수 없다.
- **출처**: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:245`(`shiftCustomTodo`), `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:127`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:56`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditShiftExecutionTests.swift` › confirmAppliesOneMonthShiftToCommittedCustomTodo, customShiftOnProjectedCreateReportsStillSaving. `parentodo-ios/ParentodoTests/Integration/TodoRepositoryChainShiftTransactionTests.swift` › committedCustomTodoMonthShift.
- **trace replay**: planned. Swift 어댑터는 `shiftCustomTodo`로, Node 어댑터는 `soloPinned`로 구동한다.

### SR-072 Custom Todo 편집으로 window를 바꾸면 pin도 다시 쓴다

- **규칙**: 편집 화면에서 window를 바꾸면 `shift_intent`를 같은 window의 pinned로 다시 쓰고, precision이 `day`가 아니면 `due_at`을 `null`로 비운다.
- **예외**: 편집에는 "과거 일정 금지" 검사가 아직 없다. 결정(Q-01)으로 편집도 SR-074를 따른다.
- **코드 미반영**: `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoEdit.swift:110`과 Rules(`parentodo-ios/firestore.rules:616`)가 끝이 오늘 이전인 window로 바꾸는 편집을 거부해야 한다(SR-074).
- **출처**: `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoEdit.swift:110`.
- **TLA 모델**: no.
- **Node 테스트**: no(클라이언트 트랜잭션).
- **Swift 테스트**: no(이 규칙만 고정한 테스트를 찾지 못했다).
- **trace replay**: out of scope. 계약에 편집 동작이 없다.

### SR-073 큐에 있던 Custom Todo 생성은 배출하는 날에 맞춰 다시 고정한다

- **규칙**: 배출할 때 유효한 영수증이 있으면 그대로 쓰고, 없으면 month 선택은 오늘로 다시 고정하고(같은 window), today·tomorrow·날짜 선택은 저장된 그날을 month date 선택으로 바꾸며, week 선택은 하루 차이까지만 원래 today를 쓰고 그보다 늦으면 거부한다.
- **예외**: 거부된 week 생성은 큐를 막지 않고 거부 상태가 되며, Todo는 생기지 않는다.
- **결정 (2026-11-22, Q-08)**: 늦게 배출된 This Week·Next Week Custom Todo는 사용자가 고른 주의 미리보기 window를 pinned window로 그대로 만든다. 그 window가 이미 과거면 SR-074(Q-01)로 거부한다.
- **코드 미반영**:
  - iOS: `stabilizedCustomTodoPayload`(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift:149`)는 하루를 넘는 week 배출을 `nil`(거부)로 돌린다(같은 파일 154줄 `guard`). 거부하지 말고 저장된 `windowStart`·`windowEnd`·`precision`을 그대로 쓰는 생성으로 바꿔야 한다.
  - 서버: `planCustomTodoResolution`(`functions/src/custom-todos.js:44`)은 `selection` 없는 요청을 `invalid_selection`으로 거부한다. 명시 window를 받는 경로(`resolveCustomWindow`의 selection 없는 분기, `functions/src/lifecycle-selection.js:64`)를 이 생성에 열어야 한다.
  - 과거 판정: 배출 시점 today로 SR-074를 적용하고, 거부는 지금처럼 큐를 막지 않는 거부 상태로 둔다.
  - 같은 함수가 today·tomorrow·날짜 선택을 저장된 그날로 다시 고정할 때도, 그날이 오늘 이전이면 SR-074로 거부해야 한다.
- **출처**: `~/fuzzy-date-thermo-review-2026-11-15.md` F4, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift:137`(`stabilizedCustomTodoPayload`), `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift:170`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle-selection.test.js` › "invalid today is rejected".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/CustomTodoWeekDrainTests.swift` › weekDrainAfterMidnightKeepsPickedDay, weekDrainTwoDaysLateIsRejected. `parentodo-ios/ParentodoTests/Integration/CustomTodoDrainQueueProgressionTests.swift` › unresolvableWeekCreateDoesNotBlockTheQueue.
- **trace replay**: out of scope.

### SR-074 Custom Todo 생성·편집은 오늘 이전에 끝나는 window를 거부한다 (결정, 코드 미반영)

- **규칙**: Custom Todo를 만들거나 window를 바꾸는 편집은 `window_end`가 오늘 이후여야 하며(오늘 끝나는 window는 허용), 클라이언트 폼, 서버 resolver, Rules가 모두 검사한다.
- **예외**: 완료 기록용 과거 Custom Todo는 만들지 않는다(결정에서 기각). 제목·메모만 바꾸는 편집은 window를 쓰지 않으므로 검사하지 않는다.
- **결정 (2026-11-22, Q-01, issue #97)**: 이동과 같은 "과거 일정 금지"를 Custom Todo 생성·편집에 적용한다.
- **코드 미반영**:
  - 클라이언트 폼: `NewEditViewModel.save`(`parentodo-ios/Parentodo/Sources/ViewModels/NewEditViewModel+Saving.swift:125`)는 window를 검사하지 않는다. 끝이 오늘 이전이면 저장을 막고, 월 칩의 지난 구간(SR-032)을 고를 수 없게 한다.
  - 서버 resolver: `resolveCustomWindow`(`functions/src/lifecycle-selection.js:64`)와 `planCustomTodoResolution`(`functions/src/custom-todos.js:44`)은 계산한 window의 끝을 검사하지 않는다. 요청 `today`보다 먼저 끝나면 거부해야 한다(새 오류 코드를 `functions/src/index-todos.js:102` 근처 매핑에 넣는다).
  - Rules: `validCustomTodoScheduleFields`(`parentodo-ios/firestore.rules:616`)는 `start <= end`만 본다. 생성과 window를 바꾸는 수정에서 끝이 오늘 이전이면 거부해야 한다. Rules에는 `request.time`뿐이므로 기기 today를 막지 않도록 가장 이른 civil date(UTC−12) 기준으로 비교한다.
  - 편집: SR-072. 배출: SR-073.
- **출처**: 소유자 결정 2026-11-22(Q-01), GitHub issue #97, 위 코드 경로.
- **TLA 모델**: no(Custom Todo, today 없음).
- **Node 테스트**: no(아직 구현 전).
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: out of scope. 계약에 생성·편집 동작이 없다.

### SR-075 Custom Todo의 월·연 이동은 시작일을 월 규칙으로 옮기고 window 길이(일수)를 지킨다 (결정, 코드 미반영)

- **규칙**: Custom Todo에 월·연 offset을 주면 시작일은 월 덧셈 규칙(SR-014, 말일에서 잘림)으로 옮기고, 끝은 새 시작일에 원래 window의 일수(끝 − 시작)를 더한 날로 정한다.
- **예외**: 일·주 offset은 시작과 끝을 같은 일수만큼 옮기므로 두 방식의 결과가 같다. Guide Todo는 이 규칙이 아니라 SR-042·SR-043을 따른다.
- **결정 (2026-11-22, Q-10)**: iOS 방식으로 정한다. 서버를 고친다.
- **코드 미반영**: 서버 `planChainShiftCommit`(`functions/src/lifecycle-shift.js:213`~`215`)은 Custom Todo에도 `shiftInclusiveEnd(currentEnd, offset, start)`로 끝에 월 규칙을 따로 적용한다. 범위가 한 줄이고 `guide_id`·`subscription_id`가 없는 Todo(SR-067 조건)는 끝을 `start + (currentEnd − currentStart)일`로 정해야 한다. iOS `ScheduleShiftService.shiftCustomTodo`(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:245`)는 이미 결정과 같다.
- **결정 (2026-11-22, Q-10 예외와 설계 검토)**: 1일부터 말일까지인 Custom Todo(달 전체 window)를 옮겨 새 시작일이 1일이면 결과도 그 달 전체다(2월 1–28일 + 1개월 → 3월 1–31일). 단계 버튼, 날짜 선택기, 연 offset 모두 같다. 그 밖의 Custom Todo 이동은 일수를 지킨다(위 규칙). 서버로 가는 요청 형식(wire)은 바꾸지 않는다.
- **코드 미반영(달 전체 예외)**: iOS `shiftCustomTodo`(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:245`)는 끝을 늘 같은 일수만큼 옮긴다(:257 `addDays(deltaDays, to: target.windowEnd)`). 원래 window가 달 전체이고 새 시작일이 1일이면 끝을 새 달의 말일로 정해야 한다. 서버도 고친다. 앱은 일수 offset만 보내므로(`applyCustomShift`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:127`) 지금 서버는 3월 1–28일을 쓴다. 요청 형식을 바꾸지 않으려면 `planChainShiftCommit`(`functions/src/lifecycle-shift.js:214`~`215`)의 Custom Todo 경로가 "저장 window가 달 전체이고 새 시작일이 1일"이면 끝을 그 달 말일로 정해야 한다. 위 Q-10 고침(일수 유지)과 같은 곳이다.
- **영향**: iOS 앱은 Custom Todo 이동을 일수로 보낸다(`applyCustomShift`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:127`). 그래서 사용자 앱에서는 차이가 생기지 않고, 월·연 offset을 직접 보낸 callable 호출과 두 planner의 비교에서만 차이가 난다.
- **관련 기록**: `docs/research/schedule/shift-bugs-vs-formal-2026-11-22.md`(origin/fix/functions-deps-callers) :6은 `{year:1}` 이동에서 iOS와 서버가 다른 22개 경우를 적지만 세부가 없다. origin/formal/swift-replay의 parity vector 2000개 중 연 offset은 416개(Guide 340, Custom 76)이고, 알려진 차이 목록에 든 연 offset은 Custom `v0496` 하나(이 규칙)다. vector에는 anchor가 없어서 anchor 재계산 경로의 연 이동은 확인하지 못했다.
- **출처**: 소유자 결정 2026-11-22, origin/formal/swift-replay의 `ShiftParityVectorTests+KnownDifferences.swift` `custom-month-end` 분류.
- **TLA 모델**: no(Custom Todo, 월 산술 없음).
- **Node 테스트**: no(아직 구현 전). 서버를 고칠 때 같이 넣는다.
- **Swift 테스트**: yes(parity). `ShiftParityVectorTests`가 지금은 `custom-month-end` 9개 vector(v0086, v0279, v0496, v0499, v0683, v1020, v1211, v1303, v1722)를 알려진 차이로 둔다. 서버를 고치면 이 9개가 같아져야 하고, 알려진 차이 목록에서 함께 지운다(그 suite는 같아진 vector를 실패로 본다).
- **trace replay**: planned(parity vector).

## I. today와 과거 일정 금지

### SR-080 사용자 이동 뒤 어떤 window도 오늘보다 먼저 끝나지 않는다

- **규칙**: 사용자 이동이 쓰는 모든 줄(시작 Todo와 연쇄 뒤 Todo 전부)의 `window_end`가 오늘 이후여야 하며, 오늘 끝나는 window는 허용하고, 하나라도 어기면 이동 전체를 거부한다.
- **예외**:
  - iOS는 시트의 ViewModel에서 검사한다. `ScheduleShiftService`는 `today` 인자를 받지만 쓰지 않는다. Swift replay가 서비스만 구동하면 거부가 나오지 않는다(D-3).
  - 서버의 today는 UTC−12 기준이라 iOS보다 최대 하루 이상 느슨하다(SR-006). 결정(Q-03)으로 서버도 클라이언트 today를 쓴다(코드 미반영, SR-006).
  - anchor 재계산, Guide 업그레이드에는 이 규칙이 없다. Custom Todo 생성·편집은 결정(Q-01)으로 같은 규칙을 따른다(SR-074, 코드 미반영).
- **세부**: iOS 검사는 쓰기가 만들 window를 본다. ViewModel은 `store.scheduleAnchorDates(for:)`를 서비스에 넘겨 anchor 재계산 window로 판정하므로, 단계 산술 window(2월 말 + 1개월: 끝 03-28)와 실제로 쓰는 window(03-31)가 다를 때도 검사와 쓰기가 같은 window를 쓴다.
- **결정 (2026-11-22, Q-02)**: 결과(또는 연쇄 뒤 Todo 하나라도)가 여전히 과거인 이동은 지금처럼 거부한다. 코드는 이미 결정과 같다.
- **출처**: 소유자 규칙 "no past schedules"(레인 브리프), GitHub issue #97, `functions/src/lifecycle-shift.js:280`(`window_end_before_today`), `functions/src/chain-shift.js:200`, `docs/plans/testing/2026-11-14-shiftfix-guard-review.md`(:14-23), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:31`(`canApply`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:41`(`shiftedRows`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Execution.swift:92`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Execution.swift:44`(Custom Todo).
- **TLA 모델**: no(today 없음).
- **Node 테스트**: yes. `functions/test/shift-past-window.test.js` › "a move whose window ends before today is refused", "a pinned window that ends before today is refused", "a chain move is refused when a successor would end before today", "a move whose window ends today is allowed".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditResolvedWindowTests.swift` › stepperPastWindowIsRejected, calendarPastWindowIsRejected, windowEndingTodayIsAllowed. `parentodo-ios/ParentodoTests/ScheduleEditShiftPastWindowTests.swift` › chainShiftRefusesWhollyPastSuccessor, soloMonthShiftRefusesPastClampedEnd. 서비스가 today와 무관하다는 것은 `parentodo-ios/ParentodoTests/ScheduleShiftTodayInclusionTests.swift` › test_chainShiftResultIsIndependentOfTodayArgument가 고정한다.
- **trace replay**: planned. 계약 오류 이름 `past_window` ↔ Node `window_end_before_today`, Swift는 ViewModel 거부(`invalidTargetGuidance` 메시지).

### SR-081 기한 지난 Todo는 앞으로 옮길 수 있고, 앞당기는 화살표는 막힌다

- **규칙**: 일정 시트는 결과가 과거가 되는 앞당김 단계를 비활성화하고, 뒤로 미는 단계는 늘 켜 두어 기한 지난 Todo를 앞으로 옮길 수 있게 하되, Confirm은 결과가 허용될 때만 켠다.
- **예외**: 자정이 지나면 같은 시트에서 앞당김 화살표가 꺼질 수 있다. 뒤로 밀어도 결과가 여전히 과거면 Confirm은 꺼진다(Q-02 결정, 코드와 같다).
- **출처**: `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:19`(`canStep`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:27`.
- **TLA 모델**: no.
- **Node 테스트**: n/a(화면 규칙).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditStepAvailabilityTests.swift` › overdueStepsForward, earlierArrows, chainSuccessorDisablesChainMode. `parentodo-ios/ParentodoTests/ScheduleEditDayChangeTests.swift` › dayChangeDisablesEarlierArrow.
- **trace replay**: out of scope(화면 규칙).

### SR-083 서버 거부 이유가 클라이언트에 정확히 전달되지 않는다

- **규칙**: 서버는 `window_end_before_today`·`target_not_pending`·`target_not_in_scope`·`guide_anchor_conflict`를 `failed-precondition`으로 돌려주고, iOS는 모든 `FAILED_PRECONDITION`을 `.stale`(다른 기기의 수정)로 분류한다.
- **예외**: 시트 경로에서는 iOS가 과거 일정과 conflict 구독을 먼저 걸러 서버까지 가지 않는다. 큐에 있다 늦게 배출된 이동은 서버에서 거부되고 stale로 처리된다.
- **갱신(`a4d0ef25`)**: `guide_anchor_conflict`는 이제 `failed-precondition` 목록에 있다(`functions/src/index-todos.js:83`). 그래서 `internal`이 아니라 `failed-precondition`으로 가고, iOS는 이것도 `.stale`로 분류한다. 발견 B-3의 "internal" 부분은 고쳐졌고 분류 문제는 남는다.
- **결정 (2026-11-22, Q-09)**: `window_end_before_today` 거부는 "다른 기기의 수정"이 아니라 "과거 일정이라 옮기지 않았다"로 알린다.
- **코드 미반영**: 서버는 이미 이유를 메시지로 보낸다(`callableError`가 `HttpsError(code, reason)`, `functions/src/index-shared.js:15`). iOS `TodoLifecycleAPIErrorMapping.isStale`(`parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift:54`)이 그 메시지를 보기 전에 모든 `FAILED_PRECONDITION`을 `.stale`로 바꾼다. `window_end_before_today`를 따로 분류하는 오류(재시도 없음)를 `isStale`보다 먼저 두고, 큐 실패 매핑(`parentodo-ios/Parentodo/Sources/Repositories/TodoMutationOperationFailure.swift:88`)과 문구(`parentodo-ios/Parentodo/Sources/Models/ErrorText+Lifecycle.swift:190` 근처)를 더해야 한다. `guide_anchor_conflict`도 `.stale`로 분류되는 문제(발견 B-3의 남은 부분)는 이 결정과 별개로 남는다.
- **출처**: `functions/src/index-todos.js:81`, `functions/src/index-shared.js:15`(`callableError`), `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift:54`(`isStale`).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no.
- **trace replay**: planned. replay 어댑터의 오류 코드 표가 이 매핑을 쓰지 않도록 planner의 `Error.message`를 직접 읽는다.

## J. 완료, 되돌리기, `occurred_on`

### SR-090 완료는 상태와 기록만 바꾼다

- **규칙**: 완료는 pending → done으로 바꾸고 `completed_at`(서버 시각), `completed_by`(행위자), 선택 입력 `occurred_on`(civil date, 화면 기본값은 오늘)만 쓰며 window·intent·`sort_order`는 바꾸지 않는다.
- **예외**: 완료·되돌리기는 서버 함수 없이 클라이언트 Firestore 쓰기와 Rules로 처리한다.
- **결정 (2026-11-22, Q-06)**: `occurred_on`은 미래일 수 없다(오늘까지). 과거 날짜는 window보다 한참 이전이어도 허용한다.
- **코드 미반영**: iOS 화면은 이미 오늘까지만 고르게 한다(`parentodo-ios/Parentodo/Sources/Views/Main/TodoCompletionDateSheet.swift:42`, `in: ...Date()`). Rules는 형식만 본다(`validOptionalCivilDate`, `parentodo-ios/firestore.rules:505` 완료 전이, `:270`·`:312` 문서 형식). 완료 전이에서 `occurred_on`이 오늘 이후면 거부해야 한다. Rules에는 `request.time`뿐이므로 기기 today를 막지 않도록 가장 늦은 civil date(UTC+14) 기준으로 비교한다.
- **출처**: `docs/data-model-decisions.md` §2.3 "occurred_on (기록 전용 필드)", `parentodo-ios/firestore.rules:491`(`validClientStatusTransition`), `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryClientLifecycle.swift:222`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:79`.
- **TLA 모델**: yes(`OccurrenceWriteKeepsSchedule`). 상태 조건(pending에서만)도 담는다.
- **Node 테스트**: n/a(서버 함수 없음). Rules 테스트는 에뮬레이터 스위트 몫이다.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoLifecycleClientMutationTests.swift` › transitionMatchesServerFields. `parentodo-ios/ParentodoTests/FamilyDataStoreTodoMutationTests.swift` › toggleTodoOptimistic.
- **trace replay**: planned. Node 어댑터에는 구동할 실제 함수가 없다. `UNSUPPORTED Complete`를 허용 목록에 이유와 함께 넣거나, Rules 에뮬레이터로 구동해야 한다.

### SR-091 되돌리기는 완료 기록 세 가지를 함께 지운다

- **규칙**: done → pending은 `completed_at`·`completed_by`·`occurred_on`을 모두 `null`로 지우고, window·intent·`sort_order`는 그대로 둔다.
- **예외**: 결정(2026-11-22)으로 되돌린 Todo의 window는 그대로 두지 않는다. anchor가 바뀌었으면 현재 anchor로 다시 계산하고(SR-098), done이던 동안 놓친 연쇄 이동을 받는다(SR-106). 둘 다 코드 미반영이다.
- **출처**: `docs/data-model-decisions.md` §2.3 "Done → Pending revert 처리 (M8 보강)", `parentodo-ios/firestore.rules:491`, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryClientLifecycle.swift:231`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:89`.
- **TLA 모델**: yes(`PendingHasNoOccurrence`, `OccurrenceWriteKeepsSchedule`).
- **Node 테스트**: n/a.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoLifecycleClientMutationTests.swift` › transitionMatchesServerFields. `parentodo-ios/ParentodoTests/FamilyDataStoreTodoMutationTests.swift` › toggleTodoOptimistic.
- **trace replay**: planned(SR-090과 같은 Node 제약).

### SR-092 pending인데 `occurred_on`이 남은 문서는 읽을 때 무시한다

- **규칙**: LWW 병합으로 `status != done && occurred_on != nil`이 생기면 쓰기를 거부하지 않고, 읽을 때 `occurred_on`을 무시한다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 "병합 경로 주의", `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift:61`.
- **TLA 모델**: no(병합 없음).
- **Node 테스트**: n/a.
- **Swift 테스트**: no(이 경우만 고정한 테스트를 찾지 못했다).
- **trace replay**: out of scope.

### SR-093 `occurred_on`은 일정 계산의 입력이 아니다

- **규칙**: 어떤 Todo의 `occurred_on`도 자기나 다른 Todo의 baseline·window·intent 계산에 들어가지 않는다.
- **예외**: 최소 간격 배지(SR-094)만 `occurred_on`을 읽는다.
- **출처**: `docs/data-model-decisions.md` §2.1 "occurred_on 비입력 불변식", `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:60`.
- **TLA 모델**: yes(`OccurrenceWriteKeepsSchedule`).
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleResolverDateTests.swift` › occurrenceDateDoesNotAffectResolvedWindow.
- **trace replay**: planned. 완료 뒤 이동해도 `occurredOn`이 남고 window는 delta만큼만 움직이는지 본다.

### SR-094 최소 간격 배지는 읽을 때 정하는 3상태다

- **규칙**: 같은 구독의 규칙 기반 pending·done Todo를 `(sort_order, id)`로 정렬한 인접 쌍에서 `effective_date = done이면 occurred_on ?? window_start, 아니면 window_start`로 `satisfied`·`violated`·`unknown`을 정하고, 저장하지 않는다.
- **예외**: 이 순서는 연쇄 순서(SR-061)와 다르다. skipped·archived·Custom Todo는 후보가 아니다. 앞 후보가 없으면 `unknown`이다. 대상 조건이 없으면(`min_interval_from_previous` 없음, 구독 없음, 후보 아님) `satisfied`다. 배지는 평가하는 뒤 Todo에만 붙고, 앞 Todo에는 같은 위반이 표시되지 않는다.
- **출처**: `docs/data-model-decisions.md` §2.3 "pair 술어 (3-state)", `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-user-scenarios.md`(보관, :9), `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-review-summary.md`(보관, :9), `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift:16`, `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift:21`(조건 없음은 `satisfied`).
- **TLA 모델**: wrong. `EffectiveDate`에 done인데 `occurredOn`이 없을 때의 `window_start` 대체가 없고(모델의 Complete는 늘 날짜를 준다), skipped·archived가 없다.
- **Node 테스트**: n/a(서버는 간격을 계산하지 않는다).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleIntervalValidatorTests.swift` › test_returnsSatisfiedWhenIntervalDoesNotApply, test_returnsUnknownWithoutPredecessor, test_returnsViolatedUsingDoneOccurrenceDate, test_usesIDToOrderEqualSortOrders, test_excludesCustomSkippedAndArchivedTodos.
- **trace replay**: out of scope(파생 읽기 값).

### SR-095 skipped와 archived는 이동하지 않고, 복원은 window를 다시 계산하지 않는다

- **규칙**: skipped·archived Todo는 이동 후보가 아니고(SR-060), 보관·복원은 상태와 보존 필드만 바꾸며 window는 그대로 둔다.
- **예외**: 원본 결정 로그 §2.2 M3는 복원 때 baseline을 다시 계산한다고 적었다. 코드는 하지 않는다(CONFLICT C-03).
- **결정 (2026-11-22, Q-07)**: 복원은 현재 anchor로 baseline을 다시 계산한다. pinned Todo는 빼고, 사용자 이동 delta(`relativeOffset`)는 유지한다(§2.2 규칙, SR-023·SR-024와 같은 계산).
- **코드 미반영**: 서버 `restoreTodo`(`functions/src/todo-lifecycle.js:64`)와 iOS `TodoLifecycleTransitionFactory.restore`(`parentodo-ios/Parentodo/Sources/Models/TodoStatusTransitionServiceTransitionFactory.swift:49`)는 상태와 보존 필드만 쓴다. anchor를 아는 규칙 기반 비pinned Guide Todo는 복원할 때 `window_start`·`window_end`를 현재 anchor + 규칙 + 기존 offset으로 다시 써야 한다(서버는 `replayGuideWindow`, `functions/src/lifecycle-shift.js:72`와 같은 계산). Rules의 복원 전이(`parentodo-ios/firestore.rules:374`)가 그 window 변경을 받는지도 확인해야 한다. 그래서 아래 규칙 문장의 "window는 그대로 둔다"는 복원에는 더 이상 맞지 않는다.
- **결정 (2026-11-22, Q-07 세부)**:
  - 다시 계산은 pending으로 돌아가는 복원에서만 한다. done으로 돌아가는 복원은 window를 그대로 둔다.
  - 다시 계산한 window가 오늘 이전에 끝나도 그대로 복원한다. 기한 지남(SR-015)으로 보인다.
  - 단독 relative 이동으로 pin을 버린 Guide Todo(SR-051)는 anchor와 그 offset으로 다시 계산한다.
  - 코드 미반영은 위와 같다. 서버 `restoreTodo`는 `previous_status`로 상태를 되돌린다(`functions/src/todo-lifecycle.js:93`, done이면 :96에서 `completed_at`을 되살림). 다시 계산은 그 값이 pending일 때만 넣는다.
- **결정 (2026-11-22, 설계 검토)**: skipped → pending(un-skip)도 같은 방식으로 현재 anchor와 사용자 offset으로 다시 계산한다(SR-098). 이 레인은 un-skip 코드 경로를 읽지 않았다.
- **출처**: `docs/data-model-decisions.md` §2.2 "Acceptance (M3)", `parentodo-ios/Parentodo/Sources/Models/TodoStatusTransitionServiceTransitionFactory.swift:49`(`restore`), `functions/src/todo-lifecycle.js:64`(`restoreTodo`).
- **TLA 모델**: no(두 상태가 없다).
- **Node 테스트**: no(복원 window를 고정한 테스트를 찾지 못했다).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoStatusTransitionServiceTests.swift` › restoreRecoversPreviousStatus.
- **trace replay**: out of scope. 계약 상태에 skipped·archived가 없다.

### SR-096 표시용 window 계산은 실패하지 않는다

- **규칙**: `ScheduleResolver.resolveWindow`는 규칙과 anchor가 있으면 다시 계산하고 intent를 적용하며, 없으면 캐시 window와 진단을, 캐시도 깨졌으면 `1970-01-01`과 `malformedCachedWindow`를 돌려준다.
- **예외**: production 호출자는 없다(테스트만 쓴다). 표시는 저장 window를 쓴다. 감싸는 `FamilyDataStore.windowResolution(for:anchor:)`(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift:149`)도 테스트(`parentodo-ios/ParentodoTests/HomeViewIdentityTests.swift:135`)만 부른다.
- **결정 (2026-11-22, 리드)**: 쓰이지 않는 표시 경로 `resolveWindow(todo:anchor:)`를 지운다. 코드 미반영: `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:60`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift:149`와 이를 부르는 테스트를 함께 정리한다. 지우면 이 규칙(SR-096)도 없앤다.
- **출처**: `docs/data-model-decisions.md` §2.1 "Resolve 로직", `docs/architecture/ScheduleShiftService.md`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:60`.
- **낡은 서술**: S-16. `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary.md`(보관, :113)는 `resolveWindow`가 끝에 offset을 그대로 더한다고 적었다. 지금 relativeOffset 경로는 포함 끝 규칙(`applyingAsSingleTodoOffset(toWindowEnd:)`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:111`, SR-042)을 쓴다(코드 읽기로 확인, 실행하지 않음).
- **TLA 모델**: no.
- **Node 테스트**: n/a.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleResolverDateTests.swift` › missingAnchorUsesCachedWindow, malformedCachedWindowUsesSafeFallback.
- **trace replay**: out of scope.

### SR-097 되돌리기로 최소 간격 위반이 생기면 먼저 확인 dialog를 띄운다 (결정, 코드 미반영)

- **규칙**: done → pending 되돌리기 뒤 그 Todo의 최소 간격 상태가 `violated`이면 쓰기 전에 확인 dialog를 띄우고, 사용자가 확인하면 되돌린 뒤 위반을 행 배지(SR-094)로 보인다. 위반은 쓰기를 거부하지 않는다(SR-047).
- **예외**: 위반이 아니면(`satisfied`·`unknown`) dialog 없이 되돌린다. `docs/data-model-implementation-gap-report.md` MI-03은 이 확인 상태를 범위 밖으로 남겼다.
- **결정 (2026-11-22, Q-12)**: `docs/data-model-decisions.md` §2.3 "Done → Pending revert 처리 (M8 보강)"(:543)대로 확인 dialog를 더한다.
- **코드 미반영**: `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:89`는 간격 상태를 보지 않고 바로 쓴다. 되돌리기 전에 되돌린 뒤의 `intervalStatus`(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift:144`)를 구해 위반이면 확인 단계를 거쳐야 하고, 완료 행 UI에 dialog가 필요하다. 지금 Sources에는 `confirmationDialog`가 없다.
- **결정 (2026-11-22, Q-12 문구)**: 새 문구를 승인했다. dialog는 "B는 A보다 최소 N 뒤여야 한다"는 형식으로 쓰고, 배지 이름은 "Interval conflict"다. `docs/data-model-decisions.md` :543의 원래 문구와 다른 것은 받아들였다.
- **현재 코드**: dialog 없이 되돌리고, 위반은 행 배지로만 보인다.
- **출처**: 소유자 결정 2026-11-22(Q-12), `docs/data-model-decisions.md` :543, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:89`(간격 참조 없음), `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift:144`(간격 상태의 유일한 store 진입점).
- **TLA 모델**: no.
- **Node 테스트**: n/a(서버 함수 없음).
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: out of scope.

### SR-098 anchor가 바뀐 뒤의 되돌리기와 un-skip은 현재 anchor로 window를 다시 계산한다 (결정, 코드 미반영)

- **규칙**: anchor가 바뀐 뒤 done → pending 되돌리기나 skipped → pending(un-skip)을 하면, anchor를 아는 규칙 기반 비pinned Guide Todo의 window를 현재 anchor + 규칙 + 사용자 offset(`relativeOffset`)으로 다시 계산한다. anchor가 그대로면 window를 그대로 둔다(SR-091).
- **예외**: pinned Todo, Custom Todo, anchor를 모르는 Guide Todo는 window를 그대로 둔다. 다시 계산한 window가 이미 끝났으면 그대로 둔다(기한 지남, SR-015). 복원은 SR-095다.
- **결정 (2026-11-22, 설계 검토)**: anchor가 바뀐 뒤 되돌리면 현재 anchor로 다시 계산하고 사용자 offset은 지킨다. un-skip도 같다.
- **코드 미반영**: 되돌리기는 window를 쓰지 않는다(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:89`, SR-091). 완료·되돌리기는 서버 함수 없이 클라이언트 쓰기와 Rules(`parentodo-ios/firestore.rules:491`)로 처리하므로, 다시 계산을 클라이언트에서 할지 서버로 옮길지는 구현 레인이 정한다. un-skip 경로는 이 레인에서 읽지 않았다.
- **출처**: 소유자 결정 2026-11-22(설계 검토, M-ANCHOR), SR-023·SR-024와 같은 계산.
- **TLA 모델**: no.
- **Node 테스트**: no(아직 구현 전).
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: out of scope(anchor 필요, D-7).

## K. 동시성과 오프라인 큐

### SR-100 이동은 내구 큐로 직렬화하고, 성공 뒤 재시도는 stale로 끝난다

- **규칙**: 이동은 `family/{familyId}/operations`의 `scheduleShift` 작업으로 큐에 들어가고, 서버는 같은 ID의 등록 내용과 요청을 비교하며(`operation_request_mismatch`), 이미 성공한 요청을 다시 보내면 `stale_updated_at`으로 거부되어 클라이언트가 terminal stale로 큐에서 지운다.
- **예외**: 등록 없는 callable 직접 호출(pinned 포함)도 받는다. 결정(Q-05)으로 `mode: "chain"`의 pinned 요청은 거부해야 한다(SR-065, 코드 미반영). 단독 pinned 직접 호출은 계속 받는다.
- **결정 (2026-11-22, Q-A)**: 서버가 이동을 적용하고도 클라이언트에는 거부로 보이는 경우(응답 유실 뒤 재전송이 `stale_updated_at`을 받는 경우)를 없앤다. 서버는 이동을 쓰는 같은 트랜잭션에서 작업 영수증을 쓰고, 같은 작업을 다시 보내면 처음 결과를 그대로 돌려준다.
- **코드 미반영**: 작업 영수증(`operationReceipts/{operationId}`)은 지금 `permanentlyDeleteTodo`에만 있다(`functions/src/todo-lifecycle.js:127`~`154`). 이동 커밋(`functions/src/chain-shift.js`)에는 영수증이 없다. 같은 방식으로 이동 트랜잭션에 영수증을 쓰고, 재전송 때 영수증의 결과를 돌려준다. 그러면 위 규칙의 "성공 뒤 재시도는 stale로 끝난다"는 없어진다.
- **출처**: `functions/src/chain-shift.js:88`(`assertChainShiftRegistration`), `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift:54`.
- **TLA 모델**: no(영속·큐 없음, SKILL.md "Modelling Boundaries").
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain conflict receipts are deterministic".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/Integration/TodoRepositoryChainShiftTransactionTests.swift` › chainShiftPreservesCommitAfterAcknowledgementFailure, directReplayEventuallyRecovers.
- **trace replay**: out of scope.

### SR-101 화면은 낙관적으로 먼저 바꾸고, 서버 결과로 덮거나 되돌린다

- **규칙**: iOS는 이동 결과를 먼저 화면에 반영하고, 서버가 돌려준 authoritative 줄로 덮으며, 실패하거나 돌아온 줄 집합이 다르면 되돌린다.
- **예외**: 사이에 다른 변경이 들어온 줄은 덮지 않는다.
- **결정 (2026-11-22, Q-F)**: 실패가 아니라 재시도 대기로 큐에 남은 이동은 낙관적으로 바꾼 새 window를 화면에 그대로 둔다. 그 Todo의 다음 편집은 그 새 window 위에서 만든다. 되돌리기는 거부가 확정됐을 때만 한다.
- **코드 미반영(확인 필요)**: 이 레인은 재시도 대기 상태의 화면 처리 코드를 읽지 않았다. M-SYNC 레인이 `persistChainShift`(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:190`)의 재시도 분기를 확인한다.
- **출처**: `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:190`(`persistChainShift`), `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:229`(`applyCommitted`).
- **TLA 모델**: no.
- **Node 테스트**: n/a.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftTransactionFailureRollsBack. `parentodo-ios/ParentodoTests/ScheduleEditShiftExecutionTests.swift` › executeShiftUsesLiveLookupNotStaleSnapshot.
- **trace replay**: out of scope.

### SR-102 큐에 있다 늦게 배출된 이동은 배출 시점의 today로 검사한다

- **규칙**: 오프라인에서 만든 이동은 배출 시점 서버의 today와 그때의 `updated_at`으로 검사하며, 그사이 결과가 과거가 되면 거부된다.
- **예외**: 없음. 클라이언트는 배출 전에 다시 검사하지 않는다.
- **결정 (2026-11-22, Q-09)**: 배출 때 결과가 과거면 지금처럼 거부한다(오늘로 맞추거나 서버 검사를 건너뛰지 않는다). iOS는 이를 stale이 아니라 "과거 일정이라 옮기지 않았다"로 알린다. 배출 시점 today는 Q-03 결정으로 보낼 때의 클라이언트 today다.
- **코드 미반영**: 알림 분류는 SR-083, 요청 today는 SR-006.
- **출처**: `functions/src/chain-shift.js:200`, `functions/src/lifecycle-shift.js:280`, `docs/data-model-decisions.md` §3.2(오프라인 FIFO 큐).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no.
- **trace replay**: out of scope.

### SR-103 상태 쓰기는 상태 기록만 비교한다 (결정, 코드 미반영)

- **규칙**: 완료, 되돌리기, 보관, 복원처럼 상태만 바꾸는 쓰기는 전제 조건으로 전체 revision(`updated_at`)이 아니라 상태 기록(`status`와 `completed_at` 같은 상태 이력 필드)만 비교한다.
- **예외**: 이동은 전체 `updated_at`을 비교한다(SR-046).
- **결정 (2026-11-22, Q-B)**: 위 규칙.
- **코드 미반영**: 서버 `archiveTodo`·`restoreTodo`는 `updated_at`을 비교한다(`functions/src/todo-lifecycle.js:43`~`50`, `:79`~`86`, `stale_updated_at`). 비교 대상을 상태 기록으로 바꿔야 한다. 클라이언트 완료·되돌리기 쓰기의 전제 조건은 이 레인에서 읽지 않았다.
- **출처**: 소유자 결정 2026-11-22(M-SYNC Q-B), `functions/src/todo-lifecycle.js:43`.
- **TLA 모델**: no(sync 모델은 origin/formal/sync-model).
- **Node 테스트**: no(아직 구현 전).
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: out of scope.

### SR-104 다른 기기의 편집으로 연쇄 범위가 달라지면 "다른 곳에서 바뀜"으로 알린다 (결정, 코드 미반영)

- **규칙**: 연쇄 이동을 보낸 사이 다른 기기의 편집으로 서버의 연쇄 범위가 요청과 달라지면(`incomplete_chain_scope`), 사용자에게 "다른 곳에서 바뀌었다"(stale과 같은 안내)로 알린다.
- **예외**: 클라이언트 결함으로 범위가 틀린 요청과 구분하는 방법은 구현 레인이 정한다.
- **결정 (2026-11-22, Q-C)**: 위 규칙.
- **코드 미반영**: 서버는 `incomplete_chain_scope`를 `invalid-argument`로 돌려준다(`functions/src/index-todos.js:76`). iOS Sources에는 이 이유를 따로 다루는 곳이 없다(`rg incomplete_chain_scope` 결과 없음). 서버 코드나 iOS 분류 중 한쪽을 바꿔 stale 안내로 보이게 한다.
- **출처**: 소유자 결정 2026-11-22(M-SYNC Q-C), `functions/src/index-todos.js:76`.
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no.
- **trace replay**: out of scope.

### SR-105 한 기기의 보내기는 모두 큐 배출을 거쳐 FIFO로 간다 (결정)

- **규칙**: 한 기기에서 서버로 가는 모든 쓰기는 내구 큐 배출을 거쳐 넣은 순서대로 보낸다. 같은 부모의 두 기기 사이에는 순서를 보장하지 않는다.
- **예외**: 없음.
- **결정 (2026-11-22, Q-D)**: 위 규칙.
- **코드 상태**: 이 레인은 모든 보내기가 배출을 거치는지 확인하지 않았다(`parentodo-ios/Parentodo/Sources/Repositories/TodoMutationQueueRepository.swift`가 큐다). M-SYNC 레인이 큐를 거치지 않는 직접 호출을 찾는다.
- **출처**: 소유자 결정 2026-11-22(M-SYNC Q-D), `docs/data-model-decisions.md` §3.2(오프라인 FIFO 큐).
- **TLA 모델**: no.
- **Node 테스트**: n/a.
- **Swift 테스트**: 확인하지 않음.
- **trace replay**: out of scope.

### SR-106 완료 중 놓친 연쇄 이동은 되돌릴 때 받는다 (결정, 코드 미반영)

- **규칙**: Todo를 완료하고, 그동안 같은 구독에 연쇄 이동이 일어나 그 Todo가 done이라 빠졌다가(SR-060), 나중에 되돌리면, 되돌린 Todo도 놓친 연쇄 이동을 받아 앞뒤 Todo와의 간격을 지킨다.
- **예외**: pinned Todo는 연쇄에서처럼 pin을 옮긴다(SR-064). Custom Todo는 연쇄에 들지 않으므로 해당하지 않는다.
- **결정 (2026-11-22, Q-G)**: 위 규칙.
- **코드 미반영**: 되돌리기는 window를 쓰지 않는다(SR-091, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:89`). 놓친 이동을 어떻게 기록하고 찾을지는 M-SYNC 레인이 정한다.
- **출처**: 소유자 결정 2026-11-22(M-SYNC Q-G).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no.
- **trace replay**: planned(Complete → ShiftChain → Revert 순서).

### SR-107 앱이 닫힌 동안 생긴 거부는 다음 실행 때 한 번 보인다 (결정, 코드 미반영)

- **규칙**: 앱이 닫혀 있는 동안 큐 배출이 거부되면, 다음 실행 때 그 거부를 한 번 보인다. 보인 뒤에는 다시 보이지 않는다.
- **미결 (owner 질문)**: 앱이 살아 있는 채 백그라운드에 있는 동안 배출이 거부되면 어떻게 보이는가? 결정(Q-H)은 "닫혀 있는 동안"만 말하고, 백그라운드 거부에는 "다음 실행"이 오지 않을 수 있다. 읽기 (가): Q-H는 닫힌 앱에만 해당한다. 백그라운드 거부는 따로 모으지 않고 보통의 거부 알림 경로(SR-083)를 따른다. 읽기 (나): 백그라운드도 Q-H에 들어간다. 그 거부도 한 번 보이며, 프로세스가 살아 있으면 다음 실행이 아니라 앱이 앞으로 돌아올 때 보인다. 소유자가 정할 때까지 이 문서는 어느 쪽도 규칙으로 두지 않는다.
- **예외**: 없음. Guide 추가가 늦게 배출되어 Todo를 하나도 만들지 않은 경우의 안내(S-6, SR-029)도 이 방식이다.
- **결정 (2026-11-22, Q-H)**: 위 규칙.
- **코드 미반영(확인 필요)**: 이 레인은 실행 때의 거부 알림 코드를 읽지 않았다. 문구 분류는 SR-083이다.
- **출처**: 소유자 결정 2026-11-22(M-SYNC Q-H, S-6).
- **TLA 모델**: no.
- **Node 테스트**: n/a.
- **Swift 테스트**: no.
- **trace replay**: out of scope.

## L. Guide 구독과 업그레이드

### SR-110 다른 anchor로 다시 구독하면 거부하고 알린다 (결정, 코드 미반영)

- **규칙**: 해지한 Guide를 다시 구독할 때 고른 anchor(입학일 등)가 저장된 구독 `anchor`와 다르면 다시 구독을 거부하고 사용자에게 그 이유를 알린다.
- **예외**: anchor가 같으면 지금처럼 같은 구독 문서를 되살린다.
- **미결 (owner 질문)**: Member 출생일에서 오는 anchor(SR-020)는 어떻게 다루는가? 해지와 다시 구독 사이에 출생일이 바뀌면 anchor가 달라진다. 읽기 (가): 결정대로 다른 anchor이므로 다시 구독을 거부하고 알린다. 읽기 (나): 출생일 anchor는 다시 구독할 때 사용자가 고르는 값이 아니므로 예외로 두고 지금처럼 같은 구독 문서를 되살린다. 소유자가 정할 때까지 이 문서는 어느 쪽도 규칙으로 두지 않는다.
- **결정 (2026-11-22, 설계 검토)**: 위 규칙.
- **코드 미반영**: iOS 다시 구독은 `unsubscribed_at`·`active`·`updated_at`만 쓴다(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuidesOperation+Feature.swift:128`~`138`). 새 anchor는 쓰지 않고 비교하지도 않으므로, 다른 anchor를 골라도 옛 anchor로 조용히 되살아난다. 비교와 거부 안내를 넣어야 한다.
- **출처**: 소유자 결정 2026-11-22, `docs/data-model-decisions.md` §2.6 "재구독 정책 (Round 2)"(:1426).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: out of scope.

### SR-111 purge로 지워진 Guide Todo는 다시 구독·업그레이드 때 다시 생길 수 있다 (결정)

- **규칙**: 사용자가 보관한 Guide Todo가 purge로 지워진 뒤 다시 구독하거나 Guide를 업그레이드하면, 그 항목의 window가 끝나지 않았을 때(SR-029) pending Todo로 다시 생길 수 있다. 지운 기록(tombstone)은 두지 않는다.
- **예외**: window가 이미 끝난 항목은 만들지 않는다(SR-029).
- **결정 (2026-11-22, O-2)**: 위 규칙.
- **코드 상태**: 결정이 "tombstone을 두지 않는다"이므로 새로 넣을 코드는 없다. 이 레인은 purge(`planExpiredTodoPurge`, `functions/src/lifecycle.js`)와 다시 생성 경로를 실행해 확인하지 않았다.
- **출처**: 소유자 결정 2026-11-22(O-2).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no.
- **trace replay**: out of scope.

### SR-112 Guide 업그레이드는 번들 Guide만 기준으로 검증한다 (결정)

- **규칙**: 지금 Firestore `guides/{id}` 문서는 쓰지도 배포하지도 않는다. Guide 업그레이드 경로는 앱 번들 Guide만 기준으로 검증한다.
- **예외**: Firestore로 Guide를 배포하는 경로가 생기면 그때 배포 검사를 더한다.
- **결정 (2026-11-22, O-1)**: 위 규칙.
- **코드 상태**: 이 레인은 `guides/{id}` 읽기 경로를 확인하지 않았다. 배포 검사는 배포 경로가 생길 때의 후속 작업이다.
- **출처**: 소유자 결정 2026-11-22(O-1).
- **TLA 모델**: no.
- **Node 테스트**: n/a.
- **Swift 테스트**: n/a.
- **trace replay**: out of scope.

## CONFLICTS (문서와 코드가 다른 곳)

### C-01 단독 relative 이동의 intent

- 문서: `docs/data-model-decisions.md` §2.3 3-pattern 표 ①은 결과를 "`.relativeOffset(Δ)` — 기존 pinned 버리고 상대로 전환"으로 적는다. 기존 relativeOffset을 Δ로 바꾼다고 읽힌다.
- 코드: 기존 relativeOffset에 Δ를 더한다(SR-051, 커밋 `d0cd4a28`). 공유 trace 계약도 "더한다"다.
- 판정: 원본 결정 로그이므로 코드가 이긴다. 문서 표현이 낡았다. TLA 모델도 문서처럼 바꿔 쓴다(모델 오류 M-2).

### C-02 반복 월 이동의 드리프트

- 문서: `docs/data-model-decisions.md` §2.1 "Shift 연산자 시맨틱"은 합산 offset을 한 번에 적용하므로 드리프트가 없다고 한다.
- 다른 계약: `docs/adr/0002-civil-guide-anchor-on-subscription.md`는 anchor를 모르는 Guide Todo를 "저장된 window를 요청한 만큼" 옮긴다고 정한다.
- 코드: ADR 0002를 따른다. anchor를 모르는 Guide Todo와 Custom Todo는 월 이동을 반복하면 드리프트가 생긴다(SR-041).
- 판정: 더 늦고 구체적인 ADR 0002를 따른 코드가 계약과 맞다. §2.1의 약속은 anchor를 아는 Guide Todo에만 성립한다. 남는 제품 판단 Q-04는 "받아들인다"로 결정됐다(2026-11-22).

### C-03 복원 시 baseline 재계산

- 문서: `docs/data-model-decisions.md` §2.2 "Acceptance (M3)"는 archived → 복원할 때 현재 anchor로 baseline을 다시 계산한다고 한다.
- 코드: 서버 `restoreTodo`와 iOS `TodoLifecycleTransitionFactory.restore`는 상태와 보존 필드만 되돌린다(SR-095).
- 판정: 원본 결정 로그이므로 기본은 코드가 이긴다. 다만 보관 중에 출생일이 바뀌면 복원된 Todo가 옛 anchor의 window를 가지므로 Q-07로 올렸다. 소유자는 §2.2처럼 다시 계산하기로 결정했다(2026-11-22). 이제 결정 문서 쪽이 이기고, 코드가 바뀌어야 한다(SR-095 코드 미반영).

### C-04 today의 시간대

- 문서: `docs/data-model-decisions.md` §2.1 "(3) TimeZone"은 Phase 1에서 기기 시간대를 쓴다고 한다. §2.3 Acceptance도 `today = Date().civilDateString`이다.
- 코드: 서버 이동 검사는 UTC−12의 가장 이른 날짜를 쓴다(SR-006). 서버는 클라이언트의 시간대를 모른다.
- 판정: 서버가 기기 today를 알 수 없어서 생긴 차이다. 클라이언트 검사는 문서와 맞다. 서버 검사가 느슨한 것을 받아들일지는 Q-03이었다. 소유자는 클라이언트 today를 요청에 싣기로 결정했다(2026-11-22, SR-006 코드 미반영).

### C-05 `createCustomTodos` callable의 존재

- 문서: `docs/policies/domain/fuzzy-date-algorithm.md` "Custom Todo의 서버 window 계산"은 구형 클라이언트 호환을 위해 `createCustomTodos`가 계속 배포되어 있다고 했다.
- 다른 문서: `docs/policies/domain/firestore-data-model-contract.md`(2026-11-21)는 2026-11-13에 삭제됐다고 한다.
- 코드: `functions/` 아래에 `createCustomTodos`가 없다.
- 판정: 구현 설명 문서이므로 코드가 이긴다. 해결됨: `docs/ssot-archive` `bd66e34c`가 그 문장을 지웠다.

### C-06 anchor 재계산 대상의 intent

- 문서: `docs/data-model-decisions.md` §2.8.1의 쿼리는 `shift_intent == ".none"`인 Todo만 재계산한다. 같은 파일 §2.2는 relativeOffset Todo도 재계산하고 Δ를 다시 적용한다고 한다.
- 코드: pinned만 빼고 relativeOffset도 재계산한다(SR-024).
- 판정: 문서 안에서 서로 다르다. 코드는 §2.2를 따른다. 코드가 이긴다.

### C-07 `weekOfMonth` offset

- 문서: `docs/data-model-decisions.md` §2.1 "(2) 허용 필드 제약"은 offset에 `year`·`month`·`weekOfYear`·`day`만 허용한다.
- 코드: Swift는 문서대로 `weekOfMonth`를 거부한다. Node `validateChainIntent`는 `weekOfMonth`·`week_of_month`를 받아 7일로 접는다(SR-040).
- 판정: 저장 형식은 문서와 같다(접은 뒤 저장). 입력 허용 범위만 다르고 사용자 영향은 없다. 코드가 이긴다. 기록만 한다.

### C-08 0일 이동

- 문서: 규칙이 없다.
- 코드: Swift 단독은 0일을 만들지 않고, Node planner는 받는다(SR-053).
- 판정: 구현 차이다. replay seed로 차이만 고정한다.

### C-09 Custom Todo와 연쇄·단독 이동

- 문서: `docs/policies/domain/firestore-data-model-contract.md` "일정 이동"은 Custom Todo가 연동·단독 이동에 들어가지 않는다고 했다(iOS 기준). `docs/ssot-archive` `8a1ded95` 뒤로는 iOS는 빈 배열을 돌려주고 서버는 받는다고 적고 이 항목을 가리킨다.
- 코드: 서버 `commitChainShift`는 Custom Todo를 한 줄 범위로 받아 어떤 mode든 pinned로 쓴다(SR-067).
- 판정: iOS는 문서와 같다. 서버는 더 넓게 받지만 결과는 Custom Todo 계약(SR-070)과 맞다. 코드가 이긴다. 기록만 한다.
- 결정(2026-11-22): 소유자가 서버 쪽으로 정했다. Custom Todo를 시작으로 한 연쇄 이동은 그 Todo 하나의 pinned 단독 이동이고, iOS가 서버에 맞춘다(SR-067 코드 미반영).

### C-10 ADR 0001이 가리키는 테스트 줄

- 문서: `docs/adr/0001-guide-window-end-inclusive.md` "맥락"은 `functions/test/lifecycle.test.js:300-310`이 8일짜리 week를 고정한다고 한다.
- 코드: 그 기대값은 ADR 구현 때 7일로 바뀌었다. 그 줄은 지금 다른 테스트다.
- 판정: ADR의 맥락 서술(결정 당시 기록)이므로 고치지 않아도 된다. 줄 번호를 근거로 쓰지 않는다.

### C-11 pinned 끝의 월 이동

- 문서: `docs/data-model-decisions.md` §2.3 3-pattern ②(:386), `shiftChain` 전파(:399, :414), Acceptance(:581)는 pinned를 `.pinned(s+Δ, e+Δ, p)`로 옮긴다고 적는다.
- 코드: 끝은 `(e + 1일) + Δ − 1일`이다(SR-042, SR-052, SR-064). 일 단위 Δ에서는 같고 월 Δ에서 다르다(2월 전체 window + 1개월: `e+Δ`는 03-28, 코드는 03-31).
- 판정: 더 늦은 계약인 ADR 0001을 코드가 따른다. 결정 로그의 표현이 낡았다. 코드가 이긴다.

## 낡은 문서 서술 (대체 출처)

조사에서 찾은 낡은 서술이다. 한 줄마다 지금 기준이 되는 출처를 적는다. 문서 정리 레인(`docs/ssot-archive`)이 그 뒤 보관하거나 고친 문서는 그 상태를 함께 적는다. 보관본의 줄 번호는 보관본 기준이다.

- **S-01**: "anchor를 해석하지 못하면 이동을 거부한다"(`incomplete_guide_anchor`·`invalid_guide_anchor`·`missingAnchorTodoIds`). `docs/plans/design/2026-11-14-guide-shift-lane-report.md` :28, :71, `docs/plans/testing/2026-11-14-shiftfix-guard-review.md` :93-94, `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-replay-design.md`(보관) :112-115, `docs/plans/testing/2026-11-14-readyfix-load-review.md` :3, `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary.md`(보관) :79. 대체: ADR 0002 :76, SR-022(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:264`은 `anchorConflictTodoIds`만 본다).
- **S-02**: `docs/architecture/ScheduleShiftService.md` :20의 조건 없는 불변식("재계산 window는 저장 window와 같다"). 대체: SR-022, SR-023 예외, Q-04. 이 문장은 `docs/ssot-archive` `238030f1`에서 카탈로그 안내로 바뀌었다.
- **S-03**: `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-replay-design.md`(보관) :54("01-31 + 1개월 두 번은 03-31"). anchor를 아는 Todo에만 맞다(SR-023). 모르는 Todo는 SR-041·Q-04.
- **S-04**: `docs/data-model-decisions.md` :187, :197, :284("드리프트 없음"). 대체: C-02, SR-041, Q-04.
- **S-05**: `docs/data-model-decisions.md` :224, :579(today는 기기 시간대). 서버 쪽 대체: Q-03, SR-006, C-04.
- **S-06**: `docs/data-model-decisions.md` :2014(재계산 대상 `shift_intent == ".none"`). 대체: C-06, SR-024.
- **S-07**: `docs/data-model-decisions.md` :4001(`occurred_on` 쓰기 게이트 없음). 대체: Q-06, SR-090.
- **S-08**: `docs/data-model-decisions.md` :3230-3260(클라이언트 local compute와 batch 쓰기)과 :2114-2116(`.chainShiftConflict` Activity와 "누군가 다른 기기에서 수정했어요" 배너). 대체: SR-100, D-22, 과거 일정 거부 문구는 Q-09·SR-083.
- **S-09**: `docs/data-model-decisions.md` :2496-2504(`local_seq_num`·`device_id` 서버 순서화). 대체: SR-100.
- **S-10**: `docs/data-model-decisions.md` :3803(`MemberAnchor.date`는 Timestamp). 대체: SR-021, ADR 0002(`birth_civil_date`).
- **S-11**: `docs/archive/superseded/2026-11-22/policies/domain/data-model-decisions.integration-test-v2.md`(보관) :11(감시 필드 `birth_date`·`is_born`·`anchors`). 대체: SR-024, ADR 0002 :52.
- **S-12**: `docs/data-model-implementation-gap-report.md` MI-03 :212(최소 간격 위반은 이동을 막는다). 대체: SR-047.
- **S-13**: `docs/archive/superseded/2026-11-22/research/2026-11-13-debate-keep-list.md`(보관) :22, :107-130(`resolveCustomTodoWindow`를 클라이언트로 옮긴다). 대체: SR-033, Q-01(서버 resolver 유지).
- **S-14**: `docs/archive/superseded/2026-11-22/plans/testing/review-integration-test-scenarios.md`(보관) :253, :258, :385(`window = null`, `resolved_window`)과 :32, :97(표시 window를 anchor에서 계산). 대체: SR-001, SR-010, SR-022, SR-096.
- **S-15**: `docs/policies/domain/firestore-data-model-contract.md` :53("active 상태")과 :108(등록 없는 pinned callable 경로 유지). 대체: SR-060(pending), Q-05·SR-065. 두 줄은 `docs/ssot-archive` `8a1ded95`에서 고쳐졌다.
- **S-16**: `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary.md`(보관) :113(`resolveWindow`가 끝에 offset을 그대로 더한다). 지금 코드는 포함 끝 규칙을 쓴다(`parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:111`, SR-042, 코드 읽기로 확인).
- **S-17**: `docs/research/schedule/shift-bugs-vs-formal-2026-11-22.md` :6("이슈 #97 아직 열림"). 대체: Q-01, SR-074. 이 줄은 `docs/ssot-archive` `f954e071`에서 고쳐졌다.
- **S-18**: `docs/policies/domain/fuzzy-date-algorithm.md` :41(`createCustomTodos` 배포 중). 대체: C-05. 이 문장은 `docs/ssot-archive` `bd66e34c`에서 지워졌다.
- **문서가 맞는 곳**: `docs/data-model-decisions.md` :325(복원 때 baseline 재계산)는 Q-07과 같다. 코드가 늦다(SR-095 코드 미반영). `docs/data-model-decisions.md` :543(되돌리기 확인 dialog)은 Q-12와 같다(SR-097 코드 미반영). `docs/data-model-implementation-gap-report.md` MI-09(지난 Guide 항목 제외)는 Q-11과 같다(SR-029 코드 미반영).

## 모델 오류 (FuzzyDateScheduler.tla, FM 레인용)

- **M-1**: 연쇄 tie-break가 반대다. `AtOrAfter`가 같은 시작일에서 `sort_order`가 더 작은 Todo를 넣는다(SR-061, SR-062).
- **M-2**: 단독 relative가 offset을 Δ로 바꿔 쓴다. 코드는 더한다(SR-051).
- **M-3**: `ChainScopeExact`, `ChainIntentRule`, `SoloScopeExact`가 동작 식을 그대로 다시 쓴다. 동작이 틀려도 함께 틀리므로 아무것도 잡지 못한다(SR-050, SR-062, SR-063).
- **M-4**: SKILL.md와 `coverage.txt`의 sync는 `5421f22`(2026-11-06)이다. 그 뒤 대상 파일에 커밋이 여럿 들어왔다.
- **M-5**: anchor가 상수이고 `AnchorContained`가 실제 규칙과 맞지 않는다(SR-020). 규칙 재계산 경로가 없다(SR-023).
- **M-6**: today와 과거 일정 금지가 없다(SR-080).
- **M-7**: 이동이 상태를 보지 않는다. done Todo를 대상으로 옮기고 연쇄 범위에 넣는다(SR-045, SR-060).
- **M-8**: `Resolve`가 intent를 `none`으로 되돌리고 done Todo에도 일어난다. §2.2와 다르다(SR-024).
- **M-9**: `EffectiveDate`에 `window_start` 대체가 없다(SR-094).
- **M-10**: delta가 `{1, 7}`뿐이라 0, 음수(앞당김), 큰 delta를 탐색하지 않는다. Custom Todo, skipped, archived가 없다.
- **M-11**: `Scope` 주석이 아직 `(window_start, created_at, todo_id)`라고 쓴다.
- **M-12**: window 끝 의미(포함·배타)와 월 산술이 없다(SR-010, SR-014, SR-042).

## trace 계약과 코드의 차이 (NR·SR 레인용)

공유 계약을 바꾸지 않고 차이만 적는다. 각 항목은 replay가 실패로 드러내야 할 차이다.

- **D-1 Custom Todo의 단독 relative**: 계약은 "solo relative는 기존 relativeOffset에 더한다"이다. Node는 Custom Todo(`kind: "custom"`)를 mode와 관계없이 pinned로 쓴다(SR-067). Swift `shiftSolo`는 Custom Todo에 빈 배열을 돌려준다.
- **D-2 연쇄 범위의 상태**: 계약은 순서상 뒤의 "모든 todo"를 옮긴다고 한다. 두 코드는 pending만 옮기고 done은 건너뛴다(SR-060). 리드가 정정한 규칙(SR-062)으로 "모든"은 같은 Guide 구독의 pending Todo를 뜻한다. done과 Custom Todo는 그대로 둔다.
- **D-3 Swift의 과거 일정 거부**: `ScheduleShiftService`는 `today`를 쓰지 않는다(SR-080). Swift 어댑터가 서비스만 구동하면 `expect.ok: false` 단계가 통과하지 않는다. 거부는 `ScheduleEditViewModel`의 `canApply`에 있다.
- **D-4 Node의 today**: 서버 callable은 UTC−12 날짜를 쓴다(SR-006). Node 어댑터는 planner의 `today` 인자에 trace today를 넘기면 된다. `commitChainShift`를 거치면 `now`로 today를 맞춰야 한다.
- **D-5 done 대상**: Node는 done 대상 이동을 `target_not_pending`으로 거부한다. Swift 서비스는 거부하지 않는다(SR-045, 발견 B-1). 결정(2026-11-22)으로 Node가 맞고 Swift가 바뀐다(SR-045, SR-054).
- **D-6 0일 이동**: Swift 단독은 빈 결과, Node는 intent를 쓴다(SR-053).
- **D-7 anchor 재계산**: trace에 anchor·규칙이 없으므로 replay는 저장 window 경로만 검증한다. anchor 재계산 경로(SR-023)는 trace 형식을 넓히기 전까지 검증되지 않는다.
- **D-8 Complete·Revert의 Node 구동**: 서버 함수가 없다(SR-090). Node 어댑터는 이 둘을 허용 목록에 넣거나 Rules 에뮬레이터로 구동해야 한다.
- **D-9 pinned 단독 이동 뒤 relative 단독 이동**: anchor가 없으면 pin을 버리고 `relativeOffset(Δ)`로 새로 시작한다(SR-051). 계약에는 이 경우가 없다. seed로 고정할 것을 권한다.

## 결정됨 (2026-11-22)

소유자가 2026-11-22에 답했다(원문: 레인 메모 `owner-decisions-1122.txt`, Q-11·Q-12는 같은 날 뒤에 받은 `owner-decisions.txt`). 항목마다 결정, 기각한 선택지(한 줄, 기록용), 적용 규칙, 코드 상태를 적는다. 코드 미반영의 세부 경로는 적용 규칙에 있다.

### Q-01 Custom Todo에도 "과거 일정 금지"를 적용한다 (issue #97)

- **결정**: 1. 생성·편집 모두 오늘 이전에 끝나는 window를 막는다(클라이언트 폼, 서버 resolver, Rules).
- **기각**: 2(과거 Custom Todo를 기록용으로 허용), 3(완료 상태로 만들 때만 과거 허용).
- **적용 규칙**: SR-074(새 규칙), SR-032, SR-072, SR-073, SR-080.
- **코드**: 미반영. `parentodo-ios/Parentodo/Sources/ViewModels/NewEditViewModel+Saving.swift:125`, `functions/src/lifecycle-selection.js:64`, `functions/src/custom-todos.js:44`, `parentodo-ios/firestore.rules:616`, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoEdit.swift:110`, `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:108`.

### Q-02 기한 지난 Todo를 조금만 미는 이동은 거부한다

- **결정**: 1. 결과(또는 연쇄 뒤 Todo)가 여전히 과거인 이동은 지금처럼 거부한다.
- **기각**: 2(앞으로 미는 이동은 과거로 남아도 허용), 3(거부 대신 "오늘로 옮기기" 제안).
- **적용 규칙**: SR-080, SR-081.
- **코드**: 결정과 같다(`functions/src/lifecycle-shift.js:280`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:31`).

### Q-03 이동의 today는 클라이언트 civil today이고, 서버가 ±1일 안인지 확인한다

- **결정**: 2. 이동 요청에 클라이언트 civil today를 싣고, 서버는 서버 날짜 ±1일 안일 때만 받아 그 today로 검사한다.
- **기각**: 1(서버는 UTC−12로 느슨하게 둔다), 3(가족 시간대 `Family.timeZone`).
- **적용 규칙**: SR-006, SR-080, SR-102, C-04.
- **코드**: 미반영. `functions/src/chain-shift.js:200`, `functions/src/lifecycle-shift.js:152`, `parentodo-ios/Parentodo/Sources/Models/TodoMutationOperation.swift:94`, `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIMethods.swift:26`. Custom Todo 선택의 today(±2일, SR-034)는 이 결정의 범위가 아니다.

### Q-04 anchor를 모르는 Guide Todo의 반복 월 이동 드리프트를 받아들인다

- **결정**: 1. anchor backfill이 끝날 때까지의 과도기 동작으로 받아들인다.
- **기각**: 2(첫 이동 때 이동 전 baseline을 기억), 3(anchor 없는 Guide Todo에 월 이동 금지).
- **적용 규칙**: SR-041, C-02.
- **코드**: 결정과 같다.

### Q-05 "이것만 고정 + 이후 일정도 같이 밀기" 조합은 만들지 않는다

- **결정**: 1. 조합을 없앤다. 서버는 pinned 연쇄 경로를 거부한다.
- **기각**: 2(시작 Todo는 고정하고 뒤 Todo는 움직인 일수만큼 옮김), 3(지금처럼 둔다).
- **적용 규칙**: SR-065.
- **코드**: 미반영. `functions/src/chain-shift.js:45`, `functions/src/lifecycle-shift.js:210`.

### Q-06 `occurred_on`은 오늘까지만 허용한다

- **결정**: 2. 미래 날짜를 막는다. 과거 날짜는 허용한다.
- **기각**: 1(제한 없음), 3(미래는 막고, window에서 크게 벗어나면 확인).
- **적용 규칙**: SR-090.
- **코드**: iOS 화면은 같다(`parentodo-ios/Parentodo/Sources/Views/Main/TodoCompletionDateSheet.swift:42`). Rules는 미반영(`parentodo-ios/firestore.rules:505`).

### Q-07 복원은 현재 anchor로 baseline을 다시 계산한다

- **결정**: 2. §2.2 규칙으로 다시 계산한다(pinned 제외, 사용자 이동 delta 유지).
- **기각**: 1(상태만 되돌린다), 3(복원 뒤 Rescheduling 패널로 보낸다).
- **적용 규칙**: SR-095, C-03.
- **코드**: 미반영. `functions/src/todo-lifecycle.js:64`, `parentodo-ios/Parentodo/Sources/Models/TodoStatusTransitionServiceTransitionFactory.swift:49`, `parentodo-ios/firestore.rules:374`.

### Q-08 늦게 배출된 week Custom Todo는 고른 주의 window로 고정한다

- **결정**: 2. 사용자가 고른 주의 미리보기 window를 pinned window로 만든다. 그 window가 과거면 Q-01(SR-074)을 적용한다.
- **기각**: 1(지금처럼 거부하고 알림), 3(배출하는 날의 이번 주·다음 주로 다시 계산).
- **적용 규칙**: SR-073, SR-074.
- **코드**: 미반영. `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift:149`, `functions/src/custom-todos.js:44`.

### Q-09 늦게 배출되어 과거가 된 이동은 거부하고, 이유를 정확히 알린다

- **결정**: 1. 거부한다. iOS는 "다른 기기의 수정" 대신 "과거 일정이라 옮기지 않았다"로 알린다.
- **기각**: 2(배출 시점에 오늘로 맞춰 옮김), 3(오프라인 이동은 서버 과거 검사를 건너뜀).
- **적용 규칙**: SR-083, SR-102.
- **코드**: 거부는 같다. 알림은 미반영(`parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift:54`, `parentodo-ios/Parentodo/Sources/Repositories/TodoMutationOperationFailure.swift:88`).

### Q-10 Custom Todo의 월·연 이동은 window 길이(일수)를 지킨다 (새 parity 질문)

- **결정**: iOS 방식. 시작일은 월 규칙으로 옮기고 window 길이는 일수로 지킨다. 서버를 고친다.
- **기각**: 서버 방식(끝에도 월 규칙을 따로 적용).
- **적용 규칙**: SR-075, SR-071, SR-067.
- **코드**: 서버 미반영(`functions/src/lifecycle-shift.js:213`). parity `custom-month-end` 9개 vector가 지금 다르다.

### Q-11 Guide 추가 때 오늘 이전에 끝난 항목은 만들지 않는다

- **결정**: 1. `window_end < today`인 항목은 만들지 않는다. 화면 문구·Figma와 같다. 저장 개수 표시도 이 기준에 맞춘다.
- **기각**: 2(지금처럼 모두 만들고 화면 문구를 고친다), 3(만들지 않되 기준을 화면과 같은 `window_start < today`로 한다).
- **적용 규칙**: SR-029.
- **코드**: 미반영. `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryGuides.swift:211`, `parentodo-ios/Parentodo/Sources/Views/Contents/GuideDetailView.swift:90`, `parentodo-ios/Parentodo/Sources/Views/Contents/GuideDetailView.swift:210`.

### Q-12 되돌리기로 최소 간격 위반이 생기면 확인 dialog를 먼저 띄운다

- **결정**: 2. 결정 로그(`docs/data-model-decisions.md` :543)대로 확인 dialog를 더한다.
- **기각**: 1(지금처럼 배지만 보인다).
- **적용 규칙**: SR-097, SR-047.
- **코드**: 미반영. `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:89`, 완료 행 UI.

### 뒤이은 결정 (2026-11-22, 5차 갱신에서 반영)

원문은 레인 메모 `owner-decisions-1122.txt`다. 항목마다 결정과 적용 규칙, 코드 상태를 한 줄로 적는다. "리드"는 소유자가 아니라 리드가 정한 기술 결정이다.

- **Custom Todo 이동**:
  - 연쇄 이동의 시작 Todo가 done이면 서버처럼 거부한다. iOS 미반영(SR-045, SR-062).
  - 단독 이동의 대상이 done이면 서버처럼 거부한다. iOS 미반영(SR-054, SR-045).
  - Custom Todo를 시작으로 한 연쇄 이동은 그 Todo 하나의 pinned 단독 이동이다. iOS 미반영(SR-067, C-09).
  - 달 전체 Custom Todo를 옮겨 새 시작일이 1일이면 달 전체를 지킨다(Q-10 예외). 그 밖은 일수를 지킨다. 요청 형식은 그대로다. iOS·서버 미반영(SR-075).
- **Q-07 복원 세부**: pending 복원만 다시 계산한다. 끝난 window도 그대로 복원한다. pin을 버린 Guide Todo는 anchor + offset으로 계산한다. 미반영(SR-095).
- **동기화(M-SYNC Q-A..Q-H)**:
  - Q-A 이동 작업 영수증, 재전송은 첫 결과. 미반영(SR-100).
  - Q-B 상태 쓰기는 상태 기록만 비교. 미반영(SR-103, SR-046).
  - Q-C 범위가 달라진 연쇄는 "다른 곳에서 바뀜". 미반영(SR-104).
  - Q-D 한 기기는 FIFO 배출, 두 기기는 순서 없음. 확인 필요(SR-105).
  - Q-E 예전 전체 목록 연쇄 요청을 없앤다. 미반영(SR-062, SR-046).
  - Q-F 재시도 대기 이동은 낙관적 window를 유지. 확인 필요(SR-101).
  - Q-G 되돌린 Todo는 놓친 연쇄 이동을 받는다. 미반영(SR-106, SR-091).
  - Q-H 앱이 닫힌 동안의 거부는 다음 실행 때 한 번. 확인 필요(SR-107).
- **설계 검토(calendar, M-GUIDE, M-ANCHOR)**:
  - 지원 날짜 범위 1900–2100, 입력·출력 모두 검사, oracle도 같은 범위. 미반영(SR-008).
  - 달 전체 Custom Todo 이동(위와 같음, SR-075).
  - 연·월 덧셈은 한 번 자른다. iOS 이중 자르기는 결함. iOS 미반영(SR-014).
  - `weekOfMonth`: base 날이 목표 주 안이면 base 날부터. 1주차는 1일이 든 주. Node 미반영, iOS 확인 필요(SR-013).
  - Guide 업그레이드는 끝난 Todo를 만들지 않는다. 확인 필요(SR-026, SR-029).
  - 다른 anchor로 다시 구독하면 거부하고 알린다. 미반영(SR-110).
  - Q-11의 today는 배출할 때의 기기 today. 미반영(SR-029).
  - anchor가 바뀐 뒤 되돌리기·un-skip은 현재 anchor와 사용자 offset으로 다시 계산. 미반영(SR-098).
  - 재계산이 격자 밖 옛 Todo를 격자로 옮기는 것은 의도한 동작. 코드와 같다(SR-024).
  - 다시 계산한 pending window가 끝났으면 그대로 둔다. 코드와 같다(SR-024, SR-095).
- **리드 결정**:
  - anchor F1 고침: 대체될 때 뒤따르는 작업, Member 복원 때 civil 확인. 미반영(SR-024).
  - 새 Guide Todo는 서버가 생성 시점의 civil date로 다시 계산. 미반영(SR-029).
  - LC-G1: 업그레이드의 today는 `requestCivilToday(request, now)`(Q-03 ±1일 안의 클라이언트 today, 아니면 서버의 가장 이른 civil today). 미반영(SR-026, SR-029).
  - 쓰이지 않는 Member `anchors[]`를 더 쓰지 않는다. 미반영(SR-024).
  - conflict 거부 범위는 Node·Swift가 같아야 한다. 확인 필요(SR-022).
  - pass L 경계 파일은 스킬 폴더에 커밋한다. 검증 운영 결정이라 규칙이 없다.
  - 쓰이지 않는 `resolveWindow(todo:anchor:)` 표시 경로를 지운다. 미반영(SR-096).
- **state-graph replay**: 전체 state-graph replay는 보통의 iOS unit 실행에 남긴다. 탐색 범위는 줄이지 않고 unit 단계 시간 제한을 900초에서 1800초로 올린다(소유자). 규칙이 아니라 검증 운영 결정이다. 코드 미반영: `scripts/build/lib/test-passes.sh:30`의 `TEST_TIMEOUT` 기본값이 900이다.
- **S-6**: Guide 추가의 모든 항목이 이미 끝났으면(추가 때든 늦은 배출 때든) ko·en·ja로 안내하고, 늦은 배출이면 다음 실행 때 보인다. 미반영(SR-029, SR-107).
- **G36**: anchor를 아는 Guide Todo의 월·연 이동은 규칙과 합산 offset으로 다시 계산하고, 하루짜리는 하루로 남는다. 말일 늘림은 저장 window 경로만. relative 경로는 코드와 같고, pinned 결과 경로는 리드 판단으로 남긴다(SR-023, SR-042).
- **O-2**: purge로 지워진 Guide Todo는 끝나지 않았으면 다시 구독·업그레이드 때 다시 생길 수 있다. tombstone 없음(SR-111).
- **O-1**: Firestore `guides/{id}`는 지금 쓰지 않는다. 업그레이드는 번들로만 검증한다(SR-112).
- **Q-12 문구**: "B는 A보다 최소 N 뒤여야 한다"와 "Interval conflict" 배지 이름을 승인했다. :543과 다른 것은 받아들였다(SR-097).
- **번들 빈틈**: `{month}` target은 번들 검증에서 거부, 2월 29일 입학일 anchor는 한 번 자르기, duration의 주는 7일, duration의 `weekOfMonth`는 거부. 미반영(SR-016).

## OPEN QUESTIONS (소유자 판단 필요)

Q-01..Q-12와 뒤이은 결정은 모두 위 "결정됨 (2026-11-22)"에 있다. 열린 소유자 질문은 둘이다("미결 (owner 질문)"):

- **SR-110 출생일 anchor로 다시 구독**: 해지 뒤 출생일이 바뀌어 anchor가 달라졌을 때 (가) 거부하고 알릴지, (나) 예외로 두고 되살릴지.
- **SR-107 백그라운드 거부**: 앱이 백그라운드에 살아 있는 동안의 거부를 (가) Q-H 밖으로 두고 보통 거부 알림을 따를지, (나) Q-H에 넣어 한 번 보일지(앞으로 돌아올 때).

 리드에게 남긴 기술 판단은 하나다: G36이 결과 intent가 pinned인 월·연 이동(soloPinned, 연쇄 안의 pinned 구성원)까지 덮는지(SR-023). 구현 레인이 정할 세부(구형 클라이언트의 today 없는 요청, Rules의 today 기준)는 각 규칙의 코드 미반영에 적었다.
