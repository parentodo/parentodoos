# 일정 이동 규칙 카탈로그 (schedule-shift rules)

> 문서 분류: 현재 동작 규칙 목록(정책 수집). 기준 코드 `77aa302c`(origin/dev/build, 2026-11-22). 줄 번호는 이 커밋 기준이다. 코드가 바뀌면 줄 번호부터 다시 확인한다.
> 작성: 레인 RC(formal 규칙 카탈로그, 5단계 계획의 1단계). 이 문서는 규칙을 모으기만 한다. 코드·테스트·모델은 바꾸지 않았다.

## 이 문서를 읽는 법

일정 window, 이동(shift: 단독·연쇄), pinned/relative intent, 완료·되돌리기와 `occurred_on`, today와 "과거 일정 금지", anchor, 포함 끝, 날짜 선택, 시간대·달력, Custom Todo와 Guide Todo, 오프라인 큐 배출에 관한 규칙을 한 곳에 모은다. 3단계 trace replay(Node·Swift)와 2단계 TLA+ 모델은 이 목록의 규칙을 기준으로 삼는다.

규칙마다 다음 항목을 둔다.

- **규칙**: 한 문장.
- **예외**: 규칙이 적용되지 않는 경우.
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
- **예외**: 없음. 아래 CONFLICT C-04와 OPEN QUESTION Q-03을 본다.
- **출처**: `docs/data-model-decisions.md` §2.1 "(3) TimeZone"(Phase 1은 기기 시간대), §2.3 Acceptance(`today = Date().civilDateString`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:268`(`isoDateString`은 `.current`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:65`, `functions/src/lifecycle-shift.js:152`(`earliestCivilToday`), `functions/src/chain-shift.js:200`, `functions/src/lifecycle-selection.js:11`.
- **TLA 모델**: no. 모델에 today가 없다.
- **Node 테스트**: yes. `functions/test/shift-past-window.test.js` › "a move ending on the earliest civil date still current somewhere is allowed". `functions/test/lifecycle-selection.test.js` › "invalid today is rejected".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditDayChangeTests.swift` › dayChangeDisablesEarlierArrow.
- **trace replay**: planned. Node 어댑터는 `planChainShiftCommit`의 `today` 인자에 trace의 today를 직접 넘길 수 있다(`functions/src/lifecycle-shift.js:167`). Swift 서비스는 today를 쓰지 않는다(SR-080).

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
- **출처**: `docs/policies/domain/fuzzy-date-algorithm.md` "Guide 규칙 계산", `functions/src/lifecycle-dates.js:29`(`resolveMonthPortion`), `functions/src/lifecycle-dates.js:90`(`precisionForWindowDuration`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:58`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:194`(`derivePrecision`).
- **TLA 모델**: no. Guide duration은 상수 `<<0, 6, 27>>`이고 Guide window에는 월 구간이 없다(월 구간은 selection pass에만 있다, SR-030).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "calendar components clamp January 31 and preserve leap-day behavior".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleResolverDistanceTests.swift` › sevenDaysIsWeek, tenDaysIsPeriod, portionLateIsMonthPortion. `parentodo-ios/ParentodoTests/ScheduleResolverInvariantTests.swift` › monthPortionLateFebruaryLeap.
- **trace replay**: out of scope. trace에는 규칙과 anchor가 없다.

### SR-013 target 정렬은 base 당일을 포함한 다음 일치일이다

- **규칙**: 규칙에 `target`(일·월, `weekOfMonth`)이 있으면 `anchor + distance` 당일을 포함해 그 뒤 첫 일치일을 시작으로 쓰고, 그 달에 없는 일(31일 등)은 다음 달 1일로, `weekOfMonth`는 월요일 시작 주로 해석한다.
- **예외**: 없음.
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "영향과 구현 순서" 5, `functions/src/lifecycle-dates.js:48`(`nextMatchingDay`), `functions/src/lifecycle-dates.js:69`(`nextWeekOfMonthStart`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:43`(`alignedStart`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:59`(`firstWeekday = 2`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/guide-window-fixture.test.js` › "server window matches the iOS creation path".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_targetRuleBaselineMatchesTheServer. `parentodo-ios/ParentodoTests/ScheduleResolverResolveTests.swift` › targetWithWeekOfMonth.
- **trace replay**: out of scope(규칙 없음).

### SR-014 월 덧셈은 말일에서 잘린다

- **규칙**: 연·월 성분을 먼저 더하고 일이 그 달에 없으면 말일로 자른 뒤 주(×7)와 일을 더한다(1월 31일 + 1개월 = 2월 28일 또는 29일).
- **예외**: 없음. 같은 offset을 두 번 적용하면 한 번에 두 달을 더한 결과와 다를 수 있다(SR-041).
- **출처**: `docs/data-model-decisions.md` §2.1 "Shift 연산자 시맨틱", `functions/src/lifecycle-dates.js:249`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:37`(`addCalendar`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:172`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "calendar components clamp January 31 and preserve leap-day behavior".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DataModelSchedulePolicyTests.swift` › dateComponentsClampMonthAndYearBoundaries.
- **trace replay**: out of scope. trace delta는 일 단위다. 4단계 무작위 비교에서 월 offset을 다룬다.

### SR-015 기한 지남은 pending이고 끝이 오늘보다 이전인 Todo다

- **규칙**: `status == pending && window_end < today`(문자열 비교)이면 기한 지남이며 Rescheduling 패널에 모인다.
- **예외**: done·skipped·archived는 대상이 아니다.
- **출처**: `docs/data-model-decisions.md` §2.3 "결정", `docs/policies/domain/firestore-data-model-contract.md` "Indexes", `parentodo-ios/Parentodo/Sources/Models/OverduePendingTodoQuery.swift:12`.
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoRepositoryOverdueQueryTests.swift` › queryFiltersStatusAndWindowEndBoundary. `parentodo-ios/ParentodoTests/ScheduleRescheduleViewModelContractTests.swift` › sharedRescheduleDerivationMatchesOverdueQueryContract.
- **trace replay**: out of scope(읽기 쿼리).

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
- **예외**: 서버 거부 코드는 `guide_anchor_conflict`, iOS는 `ErrorText.shiftAnchorNeedsReview`다. 서버 callable 오류 매핑에 이 코드가 없어 클라이언트에는 `internal`로 간다(SR-083).
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "anchor를 아직 모르는 Todo의 이동", `functions/src/lifecycle-shift.js:92`(`anchorConflictTodoIds`), `functions/src/chain-shift.js:181`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleAnchor.swift:24`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:262`, `functions/test/fixtures/anchored-guide-shift.json`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "ADR 0002: only a backfill conflict subscription refuses a shift, not an anchor that is not known yet". `functions/test/anchored-guide-shift.test.js` › "shift of an anchored Guide Todo".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideShiftUnknownAnchorTests.swift` › chainShift, soloShift, conflictRefused.
- **trace replay**: planned. trace에는 anchor가 없으므로 replay는 전부 이 경로(저장 window + delta)를 탄다.

### SR-023 anchor를 알면 window를 anchor에서 다시 계산한다

- **규칙**: anchor를 알고 저장된 window가 "anchor + 규칙 + 저장 offset" 재계산과 시작일이 같으면, 이동 결과 window는 저장 window + delta가 아니라 `resolveWindow(anchor, rule, 합산 offset)`이다.
- **예외**: 재계산 시작일이 저장 시작일과 다르면(옛 base-month 정렬, civil anchor 이전 데이터) 저장 window에서 옮긴다. 저장 intent가 pinned면 늘 재계산한다(SR-051 bridge).
- **출처**: `docs/architecture/ScheduleShiftService.md` "불변식", `functions/src/lifecycle-shift.js:83`(`replaysStoredWindow`), `functions/src/lifecycle-shift.js:259`, `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:217`(`applyShiftWindow`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:239`.
- **TLA 모델**: no. 모델에는 규칙 재계산 경로가 없다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: two month shifts keep the summed offset as the source of truth", "pin: month shifts cancel back to the anchor window". `functions/test/civil-guide-anchor.test.js` › "F12: shifting a US kindergarten Todo by one day replays from the subscription anchor".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_twoMonthShiftsReplayTheSummedOffset, test_monthShiftsCancelBackToTheAnchorWindow. `parentodo-ios/ParentodoTests/GuideCivilAnchorTests.swift` › kindergartenShift.
- **trace replay**: out of scope. trace 형식에 anchor·규칙이 없다. 필요하면 FM·NR·SR이 trace에 `anchor`·`rule` 필드를 추가하는 안을 리드에게 올린다.

### SR-024 출생일 변경 재계산은 pending, 규칙 기반, 비pinned Todo만 다룬다

- **규칙**: Member `birth_civil_date`가 바뀌면 그 Member가 anchor 주인인 pending이고 pinned가 아닌 규칙 기반 Todo의 baseline을 다시 계산하며, `relativeOffset`의 Δ는 그대로 다시 적용한다.
- **예외**: done·skipped·archived와 pinned는 건드리지 않는다. `birth_civil_date`가 없거나 그대로면 재계산을 건너뛴다(`birth_date Timestamp`만 바뀐 경우 포함). 재계산으로 끝이 오늘보다 이전이 되어도 거부하지 않고 Rescheduling 패널이 잡는다.
- **출처**: `docs/data-model-decisions.md` §2.2 "결정", "재계산 가시화", `docs/adr/0002-civil-guide-anchor-on-subscription.md` "결정(제안)", `functions/src/lifecycle.js:47`(`planMemberAnchorRecalculation`), `functions/src/lifecycle-dates.js:183`(`memberAnchorRecalculationGate`).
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

## D. 날짜 선택(Custom Todo)

### SR-030 선택 종류별 window

- **규칙**: today는 그날, tomorrow는 다음 날(둘 다 `day`), thisWeek는 주 시작부터 7일, nextWeek는 그 7일 뒤 7일(`week`), month all은 1일–말일(`month`), early·mid·late는 1–10·11–20·21–말일(`monthPortion`), month date는 그날(`day`)이다.
- **예외**: iOS에서 specific date인데 날짜가 없으면 월 전체로 처리한다.
- **출처**: `docs/policies/domain/fuzzy-date-algorithm.md` 두 표, `functions/src/lifecycle-selection.js:21`, `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:71`, `parentodo-ios/Parentodo/Sources/Models/DateSelection+MonthResolution.swift:98`.
- **TLA 모델**: yes(selection pass, 불변식 12–18).
- **Node 테스트**: yes. `functions/test/lifecycle-selection.test.js` › "every selection row resolves to its expected civil window and precision". `functions/test/lifecycle-selection-invariants.test.js` › "month portions are 1-10, 11-20, and 21 to the real month end".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DateSelectionTests.swift` › thisWeekResolvesToWeekPrecision, lateFebruaryHandlesShortMonth.
- **trace replay**: out of scope. trace 계약에 생성 동작이 없다.

### SR-031 주의 시작은 클라이언트 `firstWeekday`다

- **규칙**: 주는 클라이언트 달력의 `firstWeekday`(1=일요일..7=토요일)에 시작하며, thisWeek는 오늘을 포함하는 주, nextWeek는 정확히 7일 뒤다.
- **예외**: 브리핑의 주 범위는 별도 규칙이다(이 문서 범위 밖).
- **출처**: `docs/policies/domain/fuzzy-date-algorithm.md` "사용자 날짜 선택", `functions/src/lifecycle-selection.js:53`.
- **TLA 모델**: yes(`SelectionWeekStartNormalised`).
- **Node 테스트**: yes. `functions/test/lifecycle-selection-invariants.test.js` › "every firstWeekday picks the first matching weekday on or before today".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/NewEditNonGregorianCalendarTests.swift` › saveSendsTheSheetCalendarsFirstWeekday.
- **trace replay**: out of scope.

### SR-032 월 칩은 이번 달부터 시작한다

- **규칙**: 월 칩은 이번 달부터 11개월 뒤까지 12개이고, Guide를 고르면 그 Guide의 최대 `windowEnd` 달까지이며, 그 달이 이번 달보다 이전이면 기본 12개월로 돌아간다.
- **예외**: 이번 달 칩의 early·mid 구간이나 지난 날짜도 고를 수 있어서 이미 지난 window가 생길 수 있다(Q-01).
- **출처**: `docs/policies/domain/fuzzy-date-algorithm.md` "사용자 날짜 선택", `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:108`.
- **TLA 모델**: no.
- **Node 테스트**: no(클라이언트 규칙).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DateSelectionTests.swift` › monthChipsDefaultGenerates12Months, monthChipsIgnoreAGuideRangeThatEndedBeforeThisMonth.
- **trace replay**: out of scope.

### SR-033 Custom Todo의 확정 window는 서버가 정한다

- **규칙**: 서버 `resolveCustomTodoWindow`가 `selection`·`today`·`firstWeekday`로 window를 계산해 7일짜리 영수증(`customTodoReceipts/{todoId}`)에 남기고, 클라이언트는 영수증과 같은 window로만 Todo를 쓴다.
- **예외**: `selection`이 없으면 `invalid_selection`(재시도 없음, Todo는 만들어지지 않음). 클라이언트 미리보기를 같이 보내면 서버 결과와 같아야 한다(`invalid_selection_window`). `dueAt`은 `day` precision에서만 허용한다.
- **출처**: `docs/policies/domain/fuzzy-date-algorithm.md` "Custom Todo의 서버 window 계산", `docs/policies/domain/firestore-data-model-contract.md` "Custom Todo", `functions/src/custom-todos.js:44`, `functions/src/custom-todos.js:7`(`RECEIPT_TTL_MS`), `functions/src/lifecycle-selection.js:64`.
- **TLA 모델**: no. selection pass는 유효한 입력만 탐색한다.
- **Node 테스트**: yes. `functions/test/custom-todos.test.js` › "selection is required for a custom Todo window". `functions/test/lifecycle-selection.test.js` › "an explicit window that disagrees with the selection is rejected", "a due time is only allowed on a single-day window".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/CustomTodoOptimisticCreateTests.swift` › createQueuesWithoutCallingTheServer. `parentodo-ios/ParentodoTests/Integration/CustomTodoDrainQueueProgressionTests.swift` › usableReceiptSkipsTheResolver.
- **trace replay**: out of scope.

### SR-034 선택의 today는 서버 UTC 날짜 ±2일 안이어야 한다

- **규칙**: `resolveCustomTodoWindow`는 strict civil date인 `today`가 서버 UTC 날짜에서 2일 넘게 떨어지면 `invalid_today`로 거부하고, `firstWeekday`가 1–7 정수가 아니면 `invalid_first_weekday`로 거부한다.
- **예외**: 큐 배출 시 iOS가 today를 다시 맞춘다(SR-073).
- **출처**: `docs/policies/domain/fuzzy-date-algorithm.md` "검증 규칙", `functions/src/lifecycle-selection.js:11`, `functions/src/lifecycle-selection.js:17`.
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
- **예외**: anchor를 모르는 Guide Todo(SR-022)와 Custom Todo는 저장 window에 delta를 매번 적용하므로 월 이동을 반복하면 드리프트가 생긴다(1월 31일 → 2월 28일 → 3월 28일). CONFLICT C-02, Q-04.
- **출처**: `docs/data-model-decisions.md` §2.1 "(1) DateComponents + DateComponents", `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:163`(`addingTodoSchedulingFields`), `functions/src/lifecycle-shift.js:23`, `functions/src/lifecycle-shift.js:213`(저장 window에 적용), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:231`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: a day then a month shift replays the summed components once".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_chainShiftCombinesExistingRelativeOffsetByFieldBeforePersistence. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_dayThenMonthShiftReplaysTheSummedComponentsOnce.
- **trace replay**: planned(일 단위 합산만). 월 드리프트는 4단계에서 다룬다.

### SR-042 포함 끝은 "끝 다음 날"을 옮긴 뒤 하루 뺀다

- **규칙**: 이동한 끝은 `(end + 1일) + offset − 1일`이고, 그 값이 새 시작보다 앞서면 새 시작으로 자른다.
- **예외**: 일 단위 offset에서는 `end + delta`와 같다.
- **출처**: `docs/adr/0001-guide-window-end-inclusive.md` "영향과 구현 순서" 5, `functions/src/lifecycle-dates.js:106`(`shiftInclusiveEnd`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:180`, `functions/test/fixtures/pinned-chain-shift.json`.
- **TLA 모델**: no(일 delta를 양끝에 더하는 것만 담는다. 일 단위에서는 같은 결과다).
- **Node 테스트**: yes. `functions/test/window-inclusive-end.test.js` › "a whole-month window shifted back a month into February ends on February's last day".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPinnedChainEndTests.swift` › test_chainMonthShiftOfPinnedFebruaryCoversAllOfMarch. `parentodo-ios/ParentodoTests/GuideWindowInclusiveEndTests.swift` › monthShiftKeepsMonthEnd.
- **trace replay**: planned.

### SR-043 월 구간 window의 이동

- **규칙**: 월 구간(early·mid·late) Guide window는 연·월 성분을 기준 달에 먼저 더한 뒤 구간을 다시 구하고, 일·주 성분은 양끝에 더한다(2월 late + 1개월 = 3월 21–31일).
- **예외**: anchor 재계산 경로에서만 적용된다. anchor를 모르면 저장 window에 offset을 그대로 적용한다.
- **출처**: `docs/architecture/ScheduleShiftService.md` "monthPortion", `functions/src/lifecycle-dates.js:118`, `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:280`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: a month shift keeps a month-portion window inside its portion".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_monthShiftKeepsAMonthPortionWindowInsideItsPortion.
- **trace replay**: out of scope(anchor 필요).

### SR-044 이동은 `sort_order`와 `precision`을 바꾸지 않는다

- **규칙**: 단독·연쇄 이동은 window와 intent(서버는 `anchor_offset`도)만 바꾸고 `sort_order`와 `precision`은 그대로 둔다.
- **예외**: 서버는 `anchor_offset`을 relative intent의 offset과 같게, pinned면 `null`로 쓴다.
- **출처**: `docs/data-model-decisions.md` §2.1 "sort_order 시맨틱", `docs/architecture/Todo.md`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:137`, `functions/src/lifecycle-shift.js:271`, `functions/src/lifecycle-shift.js:273`.
- **TLA 모델**: yes(`sort_order`는 상수).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift drops an existing empty anchor_offset instead of re-committing it".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftSolo_preservesSubscriptionSortOrderAndMovesOnlyTarget.
- **trace replay**: planned. 어댑터가 `sortOrder`도 비교한다.

### SR-045 이동 대상은 pending이어야 한다

- **규칙**: 이동의 시작 Todo는 pending이어야 하며, 서버는 아니면 `target_not_pending`으로 거부한다.
- **예외**: Swift `ScheduleShiftService`에는 이 검사가 없다. `shiftSolo`는 done Todo도 옮기고, `shiftWithChain`은 done 시작 Todo를 빼고 그 뒤의 pending Todo를 옮긴다(코드 읽기로 확인, 실행하지 않음. 발견 B-1).
- **출처**: `functions/src/chain-shift.js:152`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:111`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:185`.
- **TLA 모델**: wrong. `ShiftSolo`·`ShiftChain`에 상태 조건이 없어 done Todo도 옮긴다.
- **Node 테스트**: no(`target_not_pending`을 고정한 테스트가 없다).
- **Swift 테스트**: no.
- **trace replay**: planned. seed: done Todo를 대상으로 ShiftSolo·ShiftChain → `ok: false`.

### SR-046 이동은 대상 전체의 `updated_at` 전제 조건을 건다

- **규칙**: 이동 요청은 범위 안 모든 Todo의 `updated_at`을 정확히 담아야 하며, 하나라도 다르면 `stale_updated_at`과 충돌 ID를 돌려주고 아무것도 쓰지 않는다.
- **예외**: 시작 Todo가 첫 번째가 아니면 예전 클라이언트의 "전체 목록" 요청도 받는다.
- **출처**: `docs/data-model-decisions.md` §2.8.3, `docs/policies/domain/firestore-data-model-contract.md` "commitChainShift 재시도", `functions/src/lifecycle-shift.js:183`, `functions/src/lifecycle-shift.js:194`, `functions/src/chain-shift.js:163`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift commit rejects stale updated_at and reports the conflicting ids", "chain shift requires exact revision map and rejects caller-authored fields".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftTransactionFailureRollsBack.
- **trace replay**: out of scope. trace에 `updated_at`이 없다. 어댑터는 매 단계 현재 `updated_at`을 넣어야 한다.

### SR-047 최소 간격 위반은 이동을 막지 않는다

- **규칙**: `min_interval_from_previous` 위반은 어떤 쓰기도 거부하지 않고 읽을 때 파생 배지로만 보인다.
- **예외**: `stale_updated_at` 거부는 유지한다(SR-046).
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
- **예외**: 기존 intent가 pinned면 pin을 버린다. anchor를 모르면 `relativeOffset(Δ)`로 새로 시작하고, anchor를 알면 baseline 시작에서 "pinned 시작 + Δ"까지의 일수를 offset으로 쓴다(pinned bridge). Guide가 아닌 Todo는 서버에서 pinned가 된다(SR-067).
- **출처**: `docs/data-model-decisions.md` §2.3 3-pattern ①(CONFLICT C-01), 커밋 `d0cd4a28`, `functions/src/lifecycle-shift.js:241`, `functions/src/lifecycle-shift.js:252`(bridge), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:202`(`shiftSoloIntent`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:254`.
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

## G. 연쇄 이동(chain)

### SR-060 연쇄 후보는 같은 구독, 같은 Member의 pending Todo다

- **규칙**: 연쇄 후보는 시작 Todo와 `subscription_id`와 `subject_member_id`가 같은 pending Todo이며(iOS는 `guide_id`도 같아야 한다), done·skipped·archived는 옮기지도 않고 연쇄를 끊지도 않는다.
- **예외**: 구독이 없는 Guide Todo는 서버가 `target_not_in_scope`, iOS가 `missingSubscriptionScope`로 거부한다. Custom Todo는 서버에서 자기 하나가 범위가 되고(SR-067), iOS `shiftWithChain`은 빈 배열을 돌려준다.
- **출처**: `docs/data-model-decisions.md` §2.3 "Chain shift 중 done Todo 처리 (M8)", `docs/architecture/ScheduleShiftService.md`, `functions/src/chain-shift.js:154`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:103`.
- **TLA 모델**: wrong. `Scope`가 상태를 보지 않아 done Todo도 옮긴다.
- **Node 테스트**: no. 후보 필터는 `commitChainShift`(Firestore 트랜잭션) 안에 있고, planner 테스트는 이미 거른 목록을 쓴다.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPastTargetTests.swift` › test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows(done Todo 포함). `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_chainScopeExcludesTodosForAnotherSubject.
- **trace replay**: planned. Node 어댑터는 `commitChainShift`의 필터와 `sortChainCandidates`를 직접 재현하거나 `selectShiftScope`에 거른 목록을 넘겨야 한다. 어댑터에 같은 필터를 다시 쓰면 그 필터는 검증되지 않는다는 점을 보고서에 적는다.

### SR-061 연쇄 순서는 (window_start, sort_order, id) 오름차순이다

- **규칙**: 후보는 `window_start` 오름차순(코드포인트), 같으면 `sort_order` 오름차순(없으면 맨 뒤), 같으면 `id` 오름차순(코드포인트, 로캘 비교 아님)으로 정렬하고, `created_at`은 쓰지 않는다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 "정렬 tie-break (후속 결정)", `docs/architecture/Todo.md`, `functions/src/lifecycle-shift.js:57`(`sortChainCandidates`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:270`(`windowStartThenSortOrder`).
- **TLA 모델**: wrong. `AtOrAfter`가 같은 시작일에서 `sort_order`가 더 작은 Todo를 범위에 넣는다. 코드는 넣지 않는다. 주석은 아직 `created_at`이라고 쓴다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain candidates order by sort_order within the same window, not createdAt", "chain candidates sort a missing sort_order last and break ties by id", "pin: chain candidate ties use codepoint id order, not locale collation".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftChainScopeTests.swift` › test_chainShiftUsesSortOrderTieBreakWithinSameWindow, test_chainShiftFallsBackToIDWhenSortOrdersAndWindowMatch. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_chainTiesUseCodepointIDOrder.
- **trace replay**: planned.

### SR-062 연쇄 범위는 시작 Todo와 그 뒤 전체(suffix)다

- **규칙**: 연쇄 이동은 SR-061 순서에서 시작 Todo와 그 뒤의 모든 후보를 같은 delta로 한 번씩 옮기고, 앞의 후보(같은 시작일에 `sort_order`가 더 작은 것 포함)는 그대로 두며, 과거 window라고 빼지 않는다.
- **예외**: 요청의 revision 목록이 suffix와 정확히 같아야 한다(부분 범위는 `incomplete_chain_scope`). 시작 Todo가 첫 번째가 아니면 예전 "전체 목록" 요청도 받지만 쓰는 것은 suffix뿐이다.
- **출처**: `docs/data-model-decisions.md` §2.3 "chain 대상 판정", `functions/src/lifecycle-shift.js:115`(`selectShiftScope`), `functions/src/lifecycle-shift.js:179`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:108`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:162`(`isAtOrAfterTarget`).
- **TLA 모델**: wrong(SR-061 tie-break). `ChainScopeExact`는 동작의 범위 식을 그대로 다시 쓴다(M-3).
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

### SR-065 서버의 "pinned 연쇄" 요청은 뒤 Todo를 옮기지 않는다

- **규칙**: 서버 planner는 `mode: "chain"`과 pinned `chainIntent`(명시 window)를 받으면 시작 Todo만 그 window로 옮기고, 뒤 Todo는 window를 그대로 둔 채 intent만 현재 window의 pinned로 바꾼다.
- **예외**: iOS는 이 요청을 보내지 않는다. 내구 `scheduleShift` 큐 ABI는 relative offset만 표현한다. 등록 없는 callable 직접 호출에서만 생긴다.
- **출처**: `functions/src/lifecycle-shift.js:210`, `functions/src/lifecycle-shift.js:218`, `functions/src/chain-shift.js:92`, `docs/policies/domain/firestore-data-model-contract.md` "commitChainShift 재시도"(relative만 표현), `docs/data-model-decisions.md` §2.3 "대안과 기각 이유 (Round 5)"(②+체크박스 조합은 표현 불가, §4.1 위임).
- **TLA 모델**: no.
- **Node 테스트**: no(이 경로의 뒤 Todo 결과를 고정한 테스트가 없다).
- **Swift 테스트**: no(도달 불가).
- **trace replay**: out of scope. 계약의 ShiftChain은 delta만 쓴다. Q-05.

### SR-066 시작 Todo가 과거여도 연쇄는 시작 Todo를 포함한다

- **규칙**: 연쇄 범위를 날짜가 과거인지로 거르지 않으므로, 과거 시작 Todo를 옮기면 그 Todo와 뒤 Todo가 함께 옮겨진다.
- **예외**: 옮긴 결과의 끝이 오늘보다 이전이면 이동 전체를 거부한다(SR-080).
- **출처**: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:108`(주석), `docs/architecture/ScheduleShiftService.md`.
- **TLA 모델**: no(today 없음).
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPastTargetTests.swift` › test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows.
- **trace replay**: planned.

### SR-067 서버에서 Guide가 아닌 한 줄 범위는 pinned가 된다

- **규칙**: 서버 planner의 범위가 한 줄이고 그 Todo에 `guide_id`와 `subscription_id`가 없으면(Custom Todo), mode와 관계없이 결과 intent는 `pinned(새 window)`다.
- **예외**: 없음. iOS `shiftSolo`·`shiftWithChain`은 Custom Todo에 빈 배열을 돌려주고 `shiftCustomTodo`(SR-071)를 쓴다.
- **출처**: `functions/src/lifecycle-shift.js:225`, `functions/src/chain-shift.js:154`, `docs/policies/domain/firestore-data-model-contract.md` "일정 이동"(CONFLICT C-09).
- **TLA 모델**: no(Custom Todo 없음).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "soloRelative on a custom Todo keeps the pinned intent", "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: n/a(iOS는 이 경로를 쓰지 않는다).
- **trace replay**: planned. 계약의 `kind: "custom"` Todo에 ShiftSolo relative를 주면 Node는 pinned를 쓴다. 계약 규칙(relative에 더한다)과 다르다(D-1).

## H. Custom Todo

### SR-070 Custom Todo의 intent는 늘 window와 같은 pinned다

- **규칙**: Custom Todo는 `guide_id`·`subscription_id`·`schedule_rule`·`anchor_ref`·`anchor_offset`가 `null`이고, `shift_intent`는 `kind == pinned`이며 `start`·`end`·`precision`이 저장 window와 같다.
- **예외**: 없음. Rules가 강제한다.
- **출처**: `docs/policies/domain/firestore-data-model-contract.md` "Custom Todo"와 "Rules가 강제하는 항목" 4, `parentodo-ios/firestore.rules:616`(`validCustomTodoScheduleFields`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftCustomTodoPinsManualTodoAndPreservesSortOrder. `parentodo-ios/ParentodoTests/CustomTodoDocumentReadBackTests.swift` › builtDocumentDecodesThroughRepository.
- **trace replay**: planned.

### SR-071 Custom Todo 이동은 시작일을 고르고 같은 일수만큼 끝을 옮긴다

- **규칙**: Custom Todo 이동은 새 시작일을 받아 끝을 같은 일수만큼 옮기고 intent를 새 window의 pinned로 쓰며, 서버에는 그 일수를 `soloPinned`로 보낸다.
- **예외**: 화면의 월·주 단계는 시작일에만 달력 산술을 쓰고 끝은 일수로 옮긴다. 저장 전 Custom Todo(아직 큐에 있는 생성)는 옮길 수 없다.
- **출처**: `docs/policies/domain/firestore-data-model-contract.md` "일정 이동", `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:245`(`shiftCustomTodo`), `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:127`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:56`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditShiftExecutionTests.swift` › confirmAppliesOneMonthShiftToCommittedCustomTodo, customShiftOnProjectedCreateReportsStillSaving. `parentodo-ios/ParentodoTests/Integration/TodoRepositoryChainShiftTransactionTests.swift` › committedCustomTodoMonthShift.
- **trace replay**: planned. Swift 어댑터는 `shiftCustomTodo`로, Node 어댑터는 `soloPinned`로 구동한다.

### SR-072 Custom Todo 편집으로 window를 바꾸면 pin도 다시 쓴다

- **규칙**: 편집 화면에서 window를 바꾸면 `shift_intent`를 같은 window의 pinned로 다시 쓰고, precision이 `day`가 아니면 `due_at`을 `null`로 비운다.
- **예외**: 편집에는 "과거 일정 금지" 검사가 없다(issue #97, Q-01).
- **출처**: `docs/policies/domain/firestore-data-model-contract.md` "수정 경로", `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoEdit.swift:110`.
- **TLA 모델**: no.
- **Node 테스트**: no(클라이언트 트랜잭션).
- **Swift 테스트**: no(이 규칙만 고정한 테스트를 찾지 못했다).
- **trace replay**: out of scope. 계약에 편집 동작이 없다.

### SR-073 큐에 있던 Custom Todo 생성은 배출하는 날에 맞춰 다시 고정한다

- **규칙**: 배출할 때 유효한 영수증이 있으면 그대로 쓰고, 없으면 month 선택은 오늘로 다시 고정하고(같은 window), today·tomorrow·날짜 선택은 저장된 그날을 month date 선택으로 바꾸며, week 선택은 하루 차이까지만 원래 today를 쓰고 그보다 늦으면 거부한다.
- **예외**: 거부된 week 생성은 큐를 막지 않고 거부 상태가 되며, Todo는 생기지 않는다(Q-08).
- **출처**: `~/fuzzy-date-thermo-review-2026-11-15.md` F4, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift:137`(`stabilizedCustomTodoPayload`), `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift:170`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle-selection.test.js` › "invalid today is rejected".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/CustomTodoWeekDrainTests.swift` › weekDrainAfterMidnightKeepsPickedDay, weekDrainTwoDaysLateIsRejected. `parentodo-ios/ParentodoTests/Integration/CustomTodoDrainQueueProgressionTests.swift` › unresolvableWeekCreateDoesNotBlockTheQueue.
- **trace replay**: out of scope.

## I. today와 과거 일정 금지

### SR-080 사용자 이동 뒤 어떤 window도 오늘보다 먼저 끝나지 않는다

- **규칙**: 사용자 이동이 쓰는 모든 줄(시작 Todo와 연쇄 뒤 Todo 전부)의 `window_end`가 오늘 이후여야 하며, 오늘 끝나는 window는 허용하고, 하나라도 어기면 이동 전체를 거부한다.
- **예외**:
  - iOS는 시트의 ViewModel에서 검사한다. `ScheduleShiftService`는 `today` 인자를 받지만 쓰지 않는다. Swift replay가 서비스만 구동하면 거부가 나오지 않는다(D-3).
  - 서버의 today는 UTC−12 기준이라 iOS보다 최대 하루 이상 느슨하다(SR-006).
  - anchor 재계산, Guide 업그레이드, Custom Todo 생성·편집에는 이 규칙이 없다(issue #97, Q-01).
- **출처**: 소유자 규칙 "no past schedules"(레인 브리프), GitHub issue #97, `functions/src/lifecycle-shift.js:280`(`window_end_before_today`), `functions/src/chain-shift.js:200`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:31`(`canApply`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Execution.swift:92`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Execution.swift:44`(Custom Todo).
- **TLA 모델**: no(today 없음).
- **Node 테스트**: yes. `functions/test/shift-past-window.test.js` › "a move whose window ends before today is refused", "a pinned window that ends before today is refused", "a chain move is refused when a successor would end before today", "a move whose window ends today is allowed".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditResolvedWindowTests.swift` › stepperPastWindowIsRejected, calendarPastWindowIsRejected, windowEndingTodayIsAllowed. `parentodo-ios/ParentodoTests/ScheduleEditShiftPastWindowTests.swift` › chainShiftRefusesWhollyPastSuccessor, soloMonthShiftRefusesPastClampedEnd. 서비스가 today와 무관하다는 것은 `parentodo-ios/ParentodoTests/ScheduleShiftTodayInclusionTests.swift` › test_chainShiftResultIsIndependentOfTodayArgument가 고정한다.
- **trace replay**: planned. 계약 오류 이름 `past_window` ↔ Node `window_end_before_today`, Swift는 ViewModel 거부(`invalidTargetGuidance` 메시지).

### SR-081 기한 지난 Todo는 앞으로 옮길 수 있고, 앞당기는 화살표는 막힌다

- **규칙**: 일정 시트는 결과가 과거가 되는 앞당김 단계를 비활성화하고, 뒤로 미는 단계는 늘 켜 두어 기한 지난 Todo를 앞으로 옮길 수 있게 하되, Confirm은 결과가 허용될 때만 켠다.
- **예외**: 자정이 지나면 같은 시트에서 앞당김 화살표가 꺼질 수 있다.
- **출처**: `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:19`(`canStep`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:27`.
- **TLA 모델**: no.
- **Node 테스트**: n/a(화면 규칙).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditStepAvailabilityTests.swift` › overdueStepsForward, earlierArrows, chainSuccessorDisablesChainMode. `parentodo-ios/ParentodoTests/ScheduleEditDayChangeTests.swift` › dayChangeDisablesEarlierArrow.
- **trace replay**: out of scope(화면 규칙).

### SR-083 서버 거부 이유가 클라이언트에 정확히 전달되지 않는다

- **규칙**: 서버는 `window_end_before_today`·`target_not_pending`·`target_not_in_scope`를 `failed-precondition`으로, 매핑 목록에 없는 `guide_anchor_conflict`는 `internal`로 돌려주고, iOS는 모든 `FAILED_PRECONDITION`을 `.stale`(다른 기기의 수정)로 분류한다.
- **예외**: 시트 경로에서는 iOS가 과거 일정과 conflict 구독을 먼저 걸러 서버까지 가지 않는다. 큐에 있다 늦게 배출된 이동은 서버에서 거부되고 stale로 처리된다(Q-09).
- **출처**: `functions/src/index-todos.js:81`, `functions/src/index-shared.js:15`(`callableError`), `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift:54`(`isStale`).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no.
- **trace replay**: planned. replay 어댑터의 오류 코드 표가 이 매핑을 쓰지 않도록 planner의 `Error.message`를 직접 읽는다.

## J. 완료, 되돌리기, `occurred_on`

### SR-090 완료는 상태와 기록만 바꾼다

- **규칙**: 완료는 pending → done으로 바꾸고 `completed_at`(서버 시각), `completed_by`(행위자), 선택 입력 `occurred_on`(civil date, 화면 기본값은 오늘)만 쓰며 window·intent·`sort_order`는 바꾸지 않는다.
- **예외**: `occurred_on`에는 형식 검사만 있고 범위 검사(미래, window 밖)는 없다(Q-06). 완료·되돌리기는 서버 함수 없이 클라이언트 Firestore 쓰기와 Rules로 처리한다.
- **출처**: `docs/data-model-decisions.md` §2.3 "occurred_on (기록 전용 필드)", `docs/architecture/Todo.md`, `parentodo-ios/firestore.rules:491`(`validClientStatusTransition`), `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryClientLifecycle.swift:222`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:79`.
- **TLA 모델**: yes(`OccurrenceWriteKeepsSchedule`). 상태 조건(pending에서만)도 담는다.
- **Node 테스트**: n/a(서버 함수 없음). Rules 테스트는 에뮬레이터 스위트 몫이다.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoLifecycleClientMutationTests.swift` › transitionMatchesServerFields. `parentodo-ios/ParentodoTests/FamilyDataStoreTodoMutationTests.swift` › toggleTodoOptimistic.
- **trace replay**: planned. Node 어댑터에는 구동할 실제 함수가 없다. `UNSUPPORTED Complete`를 허용 목록에 이유와 함께 넣거나, Rules 에뮬레이터로 구동해야 한다.

### SR-091 되돌리기는 완료 기록 세 가지를 함께 지운다

- **규칙**: done → pending은 `completed_at`·`completed_by`·`occurred_on`을 모두 `null`로 지우고, window·intent·`sort_order`는 그대로 둔다.
- **예외**: 없음.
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
- **출처**: `docs/data-model-decisions.md` §2.1 "occurred_on 비입력 불변식", `docs/policies/domain/fuzzy-date-algorithm.md` "사용자 변경과 수행 기록", `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:60`.
- **TLA 모델**: yes(`OccurrenceWriteKeepsSchedule`).
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleResolverDateTests.swift` › occurrenceDateDoesNotAffectResolvedWindow.
- **trace replay**: planned. 완료 뒤 이동해도 `occurredOn`이 남고 window는 delta만큼만 움직이는지 본다.

### SR-094 최소 간격 배지는 읽을 때 정하는 3상태다

- **규칙**: 같은 구독의 규칙 기반 pending·done Todo를 `(sort_order, id)`로 정렬한 인접 쌍에서 `effective_date = done이면 occurred_on ?? window_start, 아니면 window_start`로 `satisfied`·`violated`·`unknown`을 정하고, 저장하지 않는다.
- **예외**: 이 순서는 연쇄 순서(SR-061)와 다르다. skipped·archived·Custom Todo는 후보가 아니다. 앞 후보가 없으면 `unknown`이다.
- **출처**: `docs/data-model-decisions.md` §2.3 "pair 술어 (3-state)", `docs/architecture/Todo.md`, `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift:16`.
- **TLA 모델**: wrong. `EffectiveDate`에 done인데 `occurredOn`이 없을 때의 `window_start` 대체가 없고(모델의 Complete는 늘 날짜를 준다), skipped·archived가 없다.
- **Node 테스트**: n/a(서버는 간격을 계산하지 않는다).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleIntervalValidatorTests.swift` › test_returnsUnknownWithoutPredecessor, test_returnsViolatedUsingDoneOccurrenceDate, test_usesIDToOrderEqualSortOrders, test_excludesCustomSkippedAndArchivedTodos.
- **trace replay**: out of scope(파생 읽기 값).

### SR-095 skipped와 archived는 이동하지 않고, 복원은 window를 다시 계산하지 않는다

- **규칙**: skipped·archived Todo는 이동 후보가 아니고(SR-060), 보관·복원은 상태와 보존 필드만 바꾸며 window는 그대로 둔다.
- **예외**: 원본 결정 로그 §2.2 M3는 복원 때 baseline을 다시 계산한다고 적었다. 코드는 하지 않는다(CONFLICT C-03, Q-07).
- **출처**: `docs/data-model-decisions.md` §2.2 "Acceptance (M3)", `parentodo-ios/Parentodo/Sources/Models/TodoStatusTransitionServiceTransitionFactory.swift:49`(`restore`), `functions/src/todo-lifecycle.js:64`(`restoreTodo`).
- **TLA 모델**: no(두 상태가 없다).
- **Node 테스트**: no(복원 window를 고정한 테스트를 찾지 못했다).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoStatusTransitionServiceTests.swift` › restoreRecoversPreviousStatus.
- **trace replay**: out of scope. 계약 상태에 skipped·archived가 없다.

### SR-096 표시용 window 계산은 실패하지 않는다

- **규칙**: `ScheduleResolver.resolveWindow`는 규칙과 anchor가 있으면 다시 계산하고 intent를 적용하며, 없으면 캐시 window와 진단을, 캐시도 깨졌으면 `1970-01-01`과 `malformedCachedWindow`를 돌려준다.
- **예외**: production 호출자는 없다(테스트만 쓴다). 표시는 저장 window를 쓴다.
- **출처**: `docs/data-model-decisions.md` §2.1 "Resolve 로직", `docs/architecture/ScheduleShiftService.md`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:60`.
- **TLA 모델**: no.
- **Node 테스트**: n/a.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleResolverDateTests.swift` › missingAnchorUsesCachedWindow, malformedCachedWindowUsesSafeFallback.
- **trace replay**: out of scope.

## K. 동시성과 오프라인 큐

### SR-100 이동은 내구 큐로 직렬화하고, 성공 뒤 재시도는 stale로 끝난다

- **규칙**: 이동은 `family/{familyId}/operations`의 `scheduleShift` 작업으로 큐에 들어가고, 서버는 같은 ID의 등록 내용과 요청을 비교하며(`operation_request_mismatch`), 이미 성공한 요청을 다시 보내면 `stale_updated_at`으로 거부되어 클라이언트가 terminal stale로 큐에서 지운다.
- **예외**: 등록 없는 callable 직접 호출(pinned 포함)도 받는다.
- **출처**: `docs/policies/domain/firestore-data-model-contract.md` "commitChainShift 재시도", `functions/src/chain-shift.js:88`(`assertChainShiftRegistration`), `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift:54`.
- **TLA 모델**: no(영속·큐 없음, SKILL.md "Modelling Boundaries").
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain conflict receipts are deterministic".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/Integration/TodoRepositoryChainShiftTransactionTests.swift` › chainShiftPreservesCommitAfterAcknowledgementFailure, directReplayEventuallyRecovers.
- **trace replay**: out of scope.

### SR-101 화면은 낙관적으로 먼저 바꾸고, 서버 결과로 덮거나 되돌린다

- **규칙**: iOS는 이동 결과를 먼저 화면에 반영하고, 서버가 돌려준 authoritative 줄로 덮으며, 실패하거나 돌아온 줄 집합이 다르면 되돌린다.
- **예외**: 사이에 다른 변경이 들어온 줄은 덮지 않는다.
- **출처**: `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:190`(`persistChainShift`), `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:229`(`applyCommitted`).
- **TLA 모델**: no.
- **Node 테스트**: n/a.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftTransactionFailureRollsBack. `parentodo-ios/ParentodoTests/ScheduleEditShiftExecutionTests.swift` › executeShiftUsesLiveLookupNotStaleSnapshot.
- **trace replay**: out of scope.

### SR-102 큐에 있다 늦게 배출된 이동은 배출 시점의 today로 검사한다

- **규칙**: 오프라인에서 만든 이동은 배출 시점 서버의 today와 그때의 `updated_at`으로 검사하며, 그사이 결과가 과거가 되면 거부된다.
- **예외**: 없음. 클라이언트는 배출 전에 다시 검사하지 않는다(Q-09).
- **출처**: `functions/src/chain-shift.js:200`, `functions/src/lifecycle-shift.js:280`, `docs/data-model-decisions.md` §3.2(오프라인 FIFO 큐).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: no.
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
- 판정: 더 늦고 구체적인 ADR 0002를 따른 코드가 계약과 맞다. §2.1의 약속은 anchor를 아는 Guide Todo에만 성립한다. 남는 제품 판단은 Q-04다.

### C-03 복원 시 baseline 재계산

- 문서: `docs/data-model-decisions.md` §2.2 "Acceptance (M3)"는 archived → 복원할 때 현재 anchor로 baseline을 다시 계산한다고 한다.
- 코드: 서버 `restoreTodo`와 iOS `TodoLifecycleTransitionFactory.restore`는 상태와 보존 필드만 되돌린다(SR-095).
- 판정: 원본 결정 로그이므로 기본은 코드가 이긴다. 다만 보관 중에 출생일이 바뀌면 복원된 Todo가 옛 anchor의 window를 가지므로 Q-07로 올린다.

### C-04 today의 시간대

- 문서: `docs/data-model-decisions.md` §2.1 "(3) TimeZone"은 Phase 1에서 기기 시간대를 쓴다고 한다. §2.3 Acceptance도 `today = Date().civilDateString`이다.
- 코드: 서버 이동 검사는 UTC−12의 가장 이른 날짜를 쓴다(SR-006). 서버는 클라이언트의 시간대를 모른다.
- 판정: 서버가 기기 today를 알 수 없어서 생긴 차이다. 클라이언트 검사는 문서와 맞다. 서버 검사가 느슨한 것을 받아들일지는 Q-03이다.

### C-05 `createCustomTodos` callable의 존재

- 문서: `docs/policies/domain/fuzzy-date-algorithm.md` "Custom Todo의 서버 window 계산"은 구형 클라이언트 호환을 위해 `createCustomTodos`가 계속 배포되어 있다고 한다.
- 다른 문서: `docs/policies/domain/firestore-data-model-contract.md`(2026-11-21)는 2026-11-13에 삭제됐다고 한다.
- 코드: `functions/` 아래에 `createCustomTodos`가 없다.
- 판정: 구현 설명 문서이므로 코드가 이긴다. `fuzzy-date-algorithm.md` 갱신 대상이다.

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

- 문서: `docs/policies/domain/firestore-data-model-contract.md` "일정 이동"은 Custom Todo가 연동·단독 이동에 들어가지 않는다고 한다(iOS 기준).
- 코드: 서버 `commitChainShift`는 Custom Todo를 한 줄 범위로 받아 어떤 mode든 pinned로 쓴다(SR-067).
- 판정: iOS는 문서와 같다. 서버는 더 넓게 받지만 결과는 Custom Todo 계약(SR-070)과 맞다. 코드가 이긴다. 기록만 한다.

### C-10 ADR 0001이 가리키는 테스트 줄

- 문서: `docs/adr/0001-guide-window-end-inclusive.md` "맥락"은 `functions/test/lifecycle.test.js:300-310`이 8일짜리 week를 고정한다고 한다.
- 코드: 그 기대값은 ADR 구현 때 7일로 바뀌었다. 그 줄은 지금 다른 테스트다.
- 판정: ADR의 맥락 서술(결정 당시 기록)이므로 고치지 않아도 된다. 줄 번호를 근거로 쓰지 않는다.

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
- **D-2 연쇄 범위의 상태**: 계약은 순서상 뒤의 "모든 todo"를 옮긴다고 한다. 두 코드는 pending만 옮기고 done은 건너뛴다(SR-060). 계약의 "모든"이 pending을 뜻하는지 리드가 확인해야 한다.
- **D-3 Swift의 과거 일정 거부**: `ScheduleShiftService`는 `today`를 쓰지 않는다(SR-080). Swift 어댑터가 서비스만 구동하면 `expect.ok: false` 단계가 통과하지 않는다. 거부는 `ScheduleEditViewModel`의 `canApply`에 있다.
- **D-4 Node의 today**: 서버 callable은 UTC−12 날짜를 쓴다(SR-006). Node 어댑터는 planner의 `today` 인자에 trace today를 넘기면 된다. `commitChainShift`를 거치면 `now`로 today를 맞춰야 한다.
- **D-5 done 대상**: Node는 done 대상 이동을 `target_not_pending`으로 거부한다. Swift 서비스는 거부하지 않는다(SR-045, 발견 B-1).
- **D-6 0일 이동**: Swift 단독은 빈 결과, Node는 intent를 쓴다(SR-053).
- **D-7 anchor 재계산**: trace에 anchor·규칙이 없으므로 replay는 저장 window 경로만 검증한다. anchor 재계산 경로(SR-023)는 trace 형식을 넓히기 전까지 검증되지 않는다.
- **D-8 Complete·Revert의 Node 구동**: 서버 함수가 없다(SR-090). Node 어댑터는 이 둘을 허용 목록에 넣거나 Rules 에뮬레이터로 구동해야 한다.
- **D-9 pinned 단독 이동 뒤 relative 단독 이동**: anchor가 없으면 pin을 버리고 `relativeOffset(Δ)`로 새로 시작한다(SR-051). 계약에는 이 경우가 없다. seed로 고정할 것을 권한다.

## OPEN QUESTIONS (소유자 판단 필요)

### Q-01 Custom Todo에도 "과거 일정 금지"를 적용할까 (issue #97)

지금은 Custom Todo 생성(월 칩의 지난 구간, 배출 때 저장일로 다시 고정한 today)과 편집에 과거 window 제한이 없다(SR-032, SR-072, SR-073).

- **1**: 같은 규칙을 적용한다. 생성·편집 모두 오늘 이전에 끝나는 window를 막는다(클라이언트 폼, 서버 resolver, Rules).
- **2**: 과거 Custom Todo를 허용한다. 이미 한 일을 기록하는 용도로 둔다. 이동(SR-080)에만 규칙을 둔다.
- **3**: 완료 상태로 만들 때만 과거 window를 허용한다(기록 모드). pending 생성·편집은 막는다.

### Q-02 기한 지난 Todo를 조금만 미는 이동

기한이 10일 지난 Todo를 3일 밀면 결과가 여전히 과거라서 거부된다. 연쇄 뒤 Todo가 과거로 남아도 이동 전체를 거부한다(SR-080, SR-081).

- **1**: 지금처럼 거부한다. 결과가 오늘 이후가 될 때까지 더 밀어야 한다.
- **2**: 결과의 끝이 이동 전보다 늦어지는 이동(앞으로 미는 이동)은 과거로 남아도 허용한다.
- **3**: 거부 대신 "오늘로 옮기기"를 제안하고, 연쇄 뒤 과거 Todo는 오늘로 맞춘다.

### Q-03 "today"는 누구의 시간대인가

iOS는 기기 시간대, 서버 이동 검사는 UTC−12, Custom Todo 선택은 클라이언트 today ±2일이다(SR-006, C-04).

- **1**: 지금처럼 둔다. 클라이언트가 엄격하게 막고 서버는 느슨한 최후 방어선이다.
- **2**: 이동 요청에 클라이언트 today를 넣고, 서버가 서버 UTC 날짜 ±1일 안인지 확인한 뒤 그 today로 검사한다.
- **3**: 가족 시간대(`Family.timeZone`, Phase 2 후보)를 두고 모든 today를 그것으로 정한다.

### Q-04 anchor를 모르는 Guide Todo의 반복 월 이동 드리프트

1월 31일 Todo를 한 달씩 두 번 밀면 3월 28일이 된다(SR-041, C-02). anchor가 채워지면 다음 이동에서 다시 계산된다.

- **1**: 받아들인다. anchor backfill이 끝나면 사라지는 과도기 동작으로 둔다.
- **2**: 첫 이동 때 저장 window와 offset을 함께 기억해(이동 전 baseline) 합산 offset을 그 baseline에 한 번 적용한다.
- **3**: anchor를 모르는 Guide Todo에는 월 단위 이동을 막고 일·주 단위만 허용한다.

### Q-05 "이것만 고정 + 이후 일정도 같이 밀기" 조합

원본 결정 로그는 이 조합(②+체크박스)을 현 구현이 표현할 수 없다며 §4.1로 넘겼다. 서버에는 pinned 연쇄 경로가 있지만 뒤 Todo를 옮기지 않는다(SR-065).

- **1**: 조합을 만들지 않는다. 서버의 pinned 연쇄 경로를 거부하도록 좁힌다.
- **2**: 조합을 만든다. 시작 Todo는 새 window에 고정하고 뒤 Todo는 시작 Todo가 움직인 일수만큼 연쇄 규칙(SR-063)으로 옮긴다.
- **3**: 지금처럼 둔다(iOS에서 도달 불가, 서버 경로는 기록만).

### Q-06 `occurred_on`의 허용 범위

지금은 형식만 검사한다. 미래 날짜나 window보다 한참 이전 날짜도 저장된다(SR-090).

- **1**: 제한하지 않는다. 기록은 사용자의 진술이다.
- **2**: 미래 날짜만 막는다(오늘까지).
- **3**: 미래를 막고, window에서 크게 벗어나면 확인을 받는다(막지는 않는다).

### Q-07 복원한 Todo의 window

보관 중에 출생일이 바뀌면 복원된 Todo는 옛 anchor로 만든 window를 가진다(SR-095, C-03).

- **1**: 지금처럼 둔다. 복원은 상태만 되돌린다.
- **2**: 복원할 때 §2.2 규칙으로 baseline을 다시 계산한다(pinned 제외, Δ 유지).
- **3**: 복원은 그대로 두고, 복원 직후 Rescheduling 패널에 "일정 확인 필요"로 보낸다.

### Q-08 늦게 배출된 week Custom Todo

오프라인에서 만든 This Week·Next Week Todo가 이틀 넘게 늦게 배출되면 거부되고 Todo가 생기지 않는다(SR-073).

- **1**: 지금처럼 거부하고 오류 알림을 띄운다.
- **2**: 사용자가 고른 주의 날짜(저장된 미리보기 window)를 그대로 pinned 기간으로 만든다.
- **3**: 배출하는 날의 이번 주·다음 주로 다시 계산해 만든다.

### Q-09 큐에 있다 늦게 배출된 이동이 과거가 된 경우

배출 때 서버가 `window_end_before_today`로 거부하고, iOS는 이를 stale로 분류해 큐에서 지운다(SR-083, SR-102).

- **1**: 지금처럼 거부한다. 다만 사용자에게 "다른 기기의 수정"이 아닌 "과거 일정이라 옮기지 않았다"로 알린다.
- **2**: 배출 시점에 결과가 과거면 오늘로 맞춰 옮긴다.
- **3**: 오프라인 이동은 서버의 과거 검사를 건너뛴다(만든 시점의 클라이언트 검사를 믿는다).
