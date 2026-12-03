# 일정 이동 규칙 카탈로그 (schedule-shift rules)

> 문서 분류: 현재 동작 규칙 목록(정책 수집). 기준 코드 `77aa302c`(origin/dev/build, 2026-11-22). 줄 번호는 이 커밋 기준이다. 코드가 바뀌면 줄 번호부터 다시 확인한다.
> 작성: 레인 RC(formal 규칙 카탈로그, 5단계 계획의 1단계). 이 문서는 규칙을 모으기만 한다. 코드·테스트·모델은 바꾸지 않았다.
> 7차 갱신(2026-11-25, 달력 oracle Round 9): 소유자 결정(2026-11-25, G36 옆) — anchor를 아는 Guide Todo의 일·주 이동은 일수를 유지한다(양끝을 같은 일수만큼 옮긴다, SR-023·SR-042). oracle(`scripts/tools/calendar-oracle/rules.py`의 `anchored_window`)과 golden G47을 이 결정으로 바꿨다. 서버와 iOS는 이미 결정과 같다.
> 6차 갱신(2026-11-24, 레인 `fix/ios-shift-rules`): 소유자 결정 세 가지와 Q-10 예외를 iOS에 반영했다. 단독 이동도 pending이 아닌 시작 Todo를 거부하고(SR-045, `ScheduleShiftService.requirePending`), 완료는 오늘 이후의 `occurred_on`을 거부하며(SR-090, `TodoUpdateMutationValidator.validateOccurredOn`), Custom Todo의 한 달 전체 window는 1일로 옮기면 한 달 전체를 유지한다(SR-075, `ScheduleShiftService.customWindowEnd`). pinned 연쇄 요청(SR-065)은 iOS에 보낼 형식이 없어 replay가 그 단계를 구동하지 않는다. Swift trace replay의 알려진 실패 115개를 모두 지웠다.
> 6차 갱신(2026-11-23, 달력 oracle 5단계): 소유자 결정 G36(anchor를 아는 Guide Todo의 월·연 이동은 규칙으로 다시 계산하고 하루짜리는 하루로 남는다, SR-023·SR-042 예외), O-2(보관 후 purge된 Guide Todo는 재구독·업그레이드에서 다시 생길 수 있다, SR-026), 번들 빈틈 결정(`{month}` target 무효, 2월 29일 입학일 단일 clamp, duration의 주는 7일·`weekOfMonth` duration 무효, SR-012·SR-013·SR-021·SR-025)과 질문 분류의 `weekOfMonth` 1주차 답(A-3, SR-013)을 옮겼다. oracle(`scripts/tools/calendar-oracle/`)이 이 규칙을 계산한다. 코드 쪽 값은 oracle 6·7단계(Node·iOS oracle 테스트)가 처음 확인하므로, 코드를 읽어 확인하지 못한 줄은 "코드 확인 전"으로 적는다.
> 5차 갱신(2026-11-23, 달력 oracle 설계 v2의 CS0): 소유자의 설계 검토 결정(2026-11-22, 달력·M-GUIDE·M-ANCHOR)을 옮겼다. 지원 날짜 범위 1900-01-01..2100-12-31(SR-001), 범위 밖 쓰기 거부 `date_out_of_range`(새 규칙 SR-008), Custom Todo 한 달 전체 모양 규칙(SR-075, Q-10), 단일 clamp(SR-014), 저장 경로 월말 늘어남 확인(SR-042, Q-04). 코드 미반영 줄의 CS1-CS5는 달력 oracle 설계 v2(§15)의 코드 변경 단위다. 이 갱신의 줄 번호는 `c299f09b` 기준이다. 예시 값의 "지금" 값은 `functions/test/calendar-findings.test.js`가 고정한다.
> 5차 갱신(2026-11-22, 레인 `fix/ios-chain-target`): 소유자 결정 두 가지(연쇄 이동의 시작 Todo가 pending이 아니면 거부한다, Custom Todo가 시작 Todo면 그 하나만 pinned로 옮긴다)를 iOS `shiftWithChain`에 반영했다. SR-045, SR-060, SR-062, SR-067, C-09, D-5를 고쳤다. 새로 적은 출처는 줄 번호 대신 함수 이름을 쓴다. 다른 줄 번호는 여전히 `77aa302c` 기준이다.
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
- **결정 (2026-11-22, 설계 검토)**: 지원 날짜 범위는 1900-01-01..2100-12-31이다. 엄격한 civil date(형식 검사)와 지원 날짜(엄격하고 범위 안)를 나눈다. 모든 경계(callable 요청 검사, planner 출력, 날짜 선택, iOS 파싱 경계)는 지원 날짜를 검사한다. 입력과 출력 모두에 적용하고, 범위 밖 쓰기는 SR-008로 거부한다. 1900년과 2100년(둘 다 평년)은 범위 안이다.
- **코드 미반영**:
  - Node(CS1): `isStrictCivilDate`(`functions/src/lifecycle-dates.js:23`)는 형식만 보고 1000-9999년을 받는다. 범위를 함께 보는 `isSupportedCivilDate`를 더해 경계에서 쓴다. Custom 월 선택의 연도 범위(`functions/src/lifecycle-selection.js:23`, 지금 1970-9999)는 1900-2100이어야 한다. 지금 1900-02 월 전체 선택은 `invalid_selection`으로 거부된다(결정 값: 1900-02-01..1900-02-28).
  - iOS(CS2): `CivilDatePolicy.parse`(`parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:29`)는 네 자리 연도면 모두 받는다. 범위 검사(`CivilDatePolicy.isSupported`)를 더해 경계에서 쓴다.
- **출처**: `docs/data-model-decisions.md` §2.1(pinned start/end는 String), `functions/src/lifecycle-dates.js:23`(`isStrictCivilDate`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:18`(`CivilDatePolicy`), `functions/src/lifecycle-shift.js:210`(이동 전 저장 window 검사).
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

- **규칙**: iOS는 기기 시간대의 오늘 civil date를, 서버 이동 검사는 요청을 평가하는 순간의 서버 시각을 요청이 실은 기기 시간대(`time_zone`, IANA id)로 바꾼 civil date를, 서버 Custom Todo 선택 계산은 클라이언트가 보낸 `today`(서버 UTC 날짜 ±2일 안)를 쓴다.
- **예외**: `time_zone`을 싣지 않은 이동 요청(이 필드가 생기기 전의 앱)은 지금 어디선가 아직 현재인 가장 이른 civil date(UTC−12)로 검사한다(아래 전환 규칙). 아래 CONFLICT C-04를 본다.
- **결정 (2026-11-22, Q-03)**: 이동 요청은 클라이언트의 civil today를 싣는다. 서버는 그 값이 서버 UTC 날짜 ±1일 안일 때만 받고, 그 today로 과거 일정 검사(SR-080)를 한다. 이 결정의 today 부분은 아래 2026-11-25 시간대 결정이 대체했다.
- **결정 (2026-11-25, `time_zone`이 없는 이동 요청, SR-029와 같은 전환 규칙)**: SR-006이 구현 레인에 맡긴 부분을 리드가 옵션 A로 정했다. Guide 업그레이드(SR-029)의 소유자 결정과 같은 규칙이다. `time_zone`이 없는 요청은 거부하지 않고 `earliestCivilToday`(UTC−12)로 검사한다. 요청의 `today` 필드는 더 읽지 않는다(있어도 쓰지 않고, 형식이 틀려도 거부하지 않는다).
- **결정 (2026-11-25, 리드, 시간대 규칙)**: 이동 요청은 `today` 대신 기기 시간대 `time_zone`(IANA id, 예: `America/Los_Angeles`, iOS는 보낼 때 `TimeZone.current.identifier`)을 싣는다. 연쇄와 단독, 직접 호출과 큐 배출 모두 같다. 서버는 요청을 평가할 때 자기 시각을 그 시간대의 civil date로 바꿔 과거 일정 검사(SR-080)를 한다. Foundation의 고정 오프셋 id(`TimeZone(secondsFromGMT:)`가 주는 `GMT+0530`, `GMT-0800`)는 실제 시간대 범위(UTC−12~UTC+14, 분은 60 미만) 안에서 그 오프셋으로 읽는다. 값이 있는데 문자열이 아니거나, 비었거나, 64자를 넘거나, IANA id 문법(`/`로 나눈 이름, 각 이름은 ASCII 글자·숫자·`_`·`+`·`-`, 첫 글자는 영문자)에 맞지 않거나(`+05:00`, U+2212 마이너스로 시작하는 `−23:59` 같은 오프셋 표기 포함), 범위 밖의 `GMT±HHMM`이거나, `Intl.DateTimeFormat`이 받지 않거나, 읽은 날이 UTC−12의 날짜보다 이르거나 UTC+14의 날짜보다 늦으면 `invalid_client_time_zone`(invalid-argument)으로 거부한다. 마지막 범위 검사는 런타임의 `Intl`이 무엇을 받든 과거 window를 현재로 만들 수 없게 한다(2026-11-26 리뷰 B1: Node 22와 26의 `Intl`은 U+2212 오프셋 id를 받는다). iOS는 이 거부를 재시도하지 않는다. `time_zone`은 내구 등록 비교(`assertChainShiftRegistration`)에 넣지 않는다. 다른 시간대에서 같은 operation을 다시 보내도 같은 요청이기 때문이다(SR-102, Q-09).
  - **이유**: 클라이언트가 찍은 today는 요청이 기기의 자정을 넘긴 뒤에 평가되면 하루 늦다. 보내는 중(토큰 갱신, 업로드, Functions cold start)에 자정이 지나거나, 멈춘 앱이 몇 시간 뒤에 요청을 보내면(보내기 주위에 background-task assertion이 없다) 어제 날짜가 실린다. 레인 server-q03(448967ff)은 서버 UTC 날짜 ±1일 안의 today를 믿었으므로 어제 끝나는 window를 쓸 수 있었다. M-SYNC에서 `NoPastWrite`가 5~7단계 만에 깨졌다. `max(클라이언트 today, earliestCivilToday)`로는 막을 수 없다. 자정 직후에는 UTC−12 날짜가 UTC−12보다 동쪽의 모든 시간대에서 아직 어제이므로, max가 오래된 값을 그대로 돌려준다. 더 좁은 경계(클라이언트 today ≥ 서버 UTC 날짜)는 UTC보다 서쪽 사용자를 하루에 여러 시간 잘못 거부한다(UTC−12 사용자는 하루 12시간). 서버가 평가하는 순간에 시간대로 날짜를 구하면 이 틈이 없고, 사용자의 실제 날짜를 쓰므로 잘못된 거부도 없다. 오프셋 표기는 IANA id가 아니다. Node 버전에 따라 받기도 하고, `-23:59`는 어떤 실제 시간대보다 이른 날을 만든다.
  - **받아들인 부작용**: 기기 시계가 틀려도 서버는 실제 날짜로 판단한다. 그래서 UI의 과거 검사(기기 시계)가 허용한 이동을 서버가 `window_end_before_today`로 거부할 수 있다.
- **코드 반영 (서버, 2026-11-25, 레인 fix/server-q03-zone)**: callable이 `data.time_zone`을 읽어(`functions/src/index-todos.js:47`) `commitChainShift`의 마지막 인자로 넘긴다(`functions/src/index-todos.js:64`). `commitChainShift`는 `chainShiftRequestFields` 바로 뒤, Todo를 읽기 전에 `shiftCivilToday`(`functions/src/client-civil-today.js`)로 그 요청의 today를 구하고(`functions/src/chain-shift.js:148`), 그 today를 `planChainShiftCommit`에 넘긴다(`functions/src/chain-shift.js:211`). 그래서 pinned 연쇄 요청은 여전히 `invalid_chain_intent`가 먼저 나온다(SR-065, 모델의 거부 순서). `invalid_client_time_zone`은 invalid-argument로 매핑한다(`functions/src/index-todos.js:74-82`). 이 레인은 레인 fix/server-q03-shift-today의 `today` 규칙(`acceptedClientCivilToday`, `invalid_client_today`)을 이동에서 걷어 냈다. Guide 업그레이드는 여전히 `today`와 `acceptedClientCivilToday`를 쓴다(SR-029).
- **코드 미반영 (iOS, 별도 레인)**:
  - 이동 요청에 `time_zone`이 없다. `TodoScheduleShiftPayload`(`parentodo-ios/Parentodo/Sources/Models/TodoMutationOperation.swift:96`)의 배출과 `TodoLifecycleChainShiftRequest`(`parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIMethods.swift:26`)가 보낼 때의 `TimeZone.current.identifier`를 실어야 하고, `today`는 싣지 않는다(레인 fix/ios-shift-zone). 내구 operation payload에는 넣지 않는다. `invalid_client_time_zone`은 재시도 없는 거부로 알린다(일반 문구).
  - parity: iOS 레인이 고치면 `ShiftParityVectorTests+KnownDifferences.swift`(origin/formal/swift-replay)의 `today-ahead` 8개 vector가 같아져야 한다. 그 suite는 같아진 vector를 실패로 보므로 목록에서 함께 지운다. 벡터 생성기 `scripts/tools/generate-shift-parity-vectors.js:143`도 아직 서버를 `earliestCivilToday(now)`로 흉내 내므로 vector의 기기 today로 바꾸고 fixture를 다시 만든다.
- **출처**: `docs/data-model-decisions.md` §2.1 "(3) TimeZone"(Phase 1은 기기 시간대), §2.3 Acceptance(`today = Date().civilDateString`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:268`(`isoDateString`은 `.current`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:60`, `functions/src/client-civil-today.js`(`shiftCivilToday`), `functions/src/chain-shift.js:148`, `functions/src/lifecycle-shift.js:157`(`earliestCivilToday`), `functions/src/lifecycle-selection.js:11`.
- **TLA 모델**: yes. FuzzyDateScheduler(M-DATE)의 today가 요청의 civil today이고, 범위 밖 today는 `today_out_of_range`로 거부한다. 시간대 규칙에서는 서버가 받는 어떤 id도 UTC−12와 UTC+14의 날짜 밖의 날을 만들지 않으므로(범위 밖이면 거부), Node replay는 범위 밖 today를 읽을 수 없는 시간대로 보내고 `invalid_client_time_zone`을 그 이유에 맞춘다(같은 거부 위치이고 아무것도 쓰지 않는다, `functions/test/formal-replay-harness.js`). SyncScheduler(M-SYNC)는 서버가 평가하는 순간의 today로 판단하고, decided·codetoday cfg에서 `NoPastWrite`(서버 쓰기는 오늘보다 먼저 시작하는 window를 만들지 않는다)를 검사한다. 클라이언트가 호출을 만들 때 찍은 날로 판단하는 변형(`Q03STAMP`, server-q03의 규칙)은 mutant이고 `NoPastWrite`를 깬다(`.agents/skills/formal-sync-scheduler/mutations.txt`).
- **Node 테스트**: yes. `functions/test/shift-time-zone.test.js` › "Q-03 zone: a request in flight across the device's local midnight is judged on the new day, not on the day it was built", "Q-03 zone: a send delayed by hours across local midnight (built 23:50 on D, evaluated 05:00 on D+1) is judged on D+1", "Q-03 zone: a UTC-12 user just after local midnight gets the true date: no past write and no false refusal", "Q-03 zone: a UTC+14 user just after local midnight gets the true date: no past write and no false refusal", "Q-03 zone: a present time_zone that is not a readable IANA id is refused as invalid_client_time_zone (invalid-argument) before any Todo is read", "Q-03 zone: a pinned chain request is refused as invalid_chain_intent before its time_zone is read (the model's order)", "Q-03 zone transition (SR-006, same rule as SR-029): a request with no time_zone checks with the earliest civil today (UTC-12), and a today field is not read", "Q-03 zone: time_zone is not part of the durable registration compare (a retry from another zone is the same request)", "Q-03 zone (review B1): a U+2212 offset id cannot write a window that is past in every real zone", "Q-03 zone: an id the runtime reads to a day outside UTC-12..UTC+14 is refused, whatever the runtime accepts", "Q-03 zone: every IANA zone the runtime knows gives a date between the UTC-12 date and the UTC+14 date". `functions/test/shift-past-window.test.js` › "a move ending on the earliest civil date still current somewhere is allowed". `functions/test/lifecycle-selection.test.js` › "invalid today is rejected".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditDayChangeTests.swift` › dayChangeDisablesEarlierArrow.
- **trace replay**: yes(Node). `functions/test/formal-trace-replay.test.js`(322)와 `functions/test/formal-state-graph-replay.test.js`는 서버가 trace의 today를 구하도록 서버 시각과 시간대를 고른다(같은 날은 UTC 정오와 `UTC`, 하루 뒤는 UTC 정오와 `Pacific/Kiritimati`, 하루 전은 UTC 06:00과 `Etc/GMT+12`, 범위 밖은 읽을 수 없는 시간대, `functions/test/formal-replay-harness.js` `clockFor`). known difference는 없다. Swift 서비스는 today를 쓰지 않는다(SR-080).

### SR-007 Guide 규칙의 달력은 그레고리력만 받는다

- **규칙**: Guide Todo를 만들 때 `schedule_rule.calendar`가 `.gregorian`이 아니면 iOS 생성 검증이 쓰기 전에 거부한다.
- **예외**: 지금 번들 Guide의 규칙 163개는 모두 `"calendar": "gregorian"`이라 실제로 거부되는 경우는 없다. 음력 Guide(Phase 2 후보)를 넣으려면 이 허용 목록을 넓혀야 한다. 이동 산술은 규칙 달력과 무관하게 그레고리력이다(SR-002).
- **출처**: `docs/data-model-decisions.md` §2.1 "Phase 1 제약"(:222), `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-user-scenarios.md`(보관, :11), `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-review-summary.md`(보관, :11), `parentodo-ios/Parentodo/Sources/Models/TodoCreateMutationValidator.swift:148`.
- **TLA 모델**: no.
- **Node 테스트**: no. `functions/src`에 calendar 검사가 없다(rg "gregorian" 결과 없음).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/FamilyDataStoreCreateValidationTests.swift` › repositoryGuideCreateRejectsUnsupportedScheduleFieldsBeforePersistence(:314의 기대 문구).
- **trace replay**: out of scope(생성 동작).

### SR-008 지원 범위 밖 날짜를 쓰는 이동·생성은 `date_out_of_range`로 거부한다 (결정, 코드 미반영)

- **규칙**: 이동(단독·연쇄)이나 생성이 쓰는 `window_start`·`window_end` 중 하나라도 1900-01-01..2100-12-31(SR-001) 밖이면 그 요청 전체를 `date_out_of_range`로 거부하고 아무 줄도 쓰지 않는다.
- **예외**: 없음. 오류 코드는 이동과 생성(M-GUIDE GR-10의 Guide 생성 포함)이 같다.
- **세부**: 서버는 이 검사를 과거 일정 검사(SR-080)보다 먼저 한다. 과거 검사는 문자열 비교라서 다섯 자리 연도("10027-01-10")를 오늘보다 앞선 날로 읽기 때문이다. callable은 failed-precondition으로 보낸다. iOS는 재시도 없는 거부로 끝내고 "지원 범위 밖 날짜"라고 알린다. 일정 시트는 결과가 거부될 화살표를 과거와 같이 끄고(SR-081), 날짜 선택기 범위는 1900-01-01..2100-12-31이다.
- **예시** (기대 값, 괄호 안은 지금 Node 값):
  - G40: Custom 2100-12-20..12-25, 스테퍼 +1개월(요청 `{day: 31}`) → 거부(지금: 2101-01-20..2101-01-25를 쓴다).
  - G41: Guide 2100-12-15..12-31, +1개월 → 거부(지금: 2101-01-15..2101-01-31을 쓴다).
  - G42: Custom 2027-01-10..01-12, callable 직접 호출 `{year: 8000}` → `date_out_of_range`(지금: `window_end_before_today`).
  - G43: Guide 1900-01-01..01-01, −1일 → `date_out_of_range`(지금: 범위 검사가 없어 과거 검사 `window_end_before_today`로 거부된다).
- **결정 (2026-11-22, 설계 검토)**: 지원 범위를 입력과 출력 모두에서 검사한다(SR-001).
- **코드 미반영**:
  - 서버(CS1): `planChainShiftCommit`(`functions/src/lifecycle-shift.js:161`)이 모든 출력 줄을 `isSupportedCivilDate`로 검사하고, `window_end_before_today` 검사(`functions/src/lifecycle-shift.js:294`) 앞에서 `date_out_of_range`를 던진다. `chainShiftRequestFields`(`functions/src/chain-shift.js:46`)는 pinned 요청 window를 검사한다. `functions/src/index-todos.js:85` 근처 오류 매핑에 `date_out_of_range`를 failed-precondition으로 넣는다. Custom 생성 resolver는 SR-001의 연도 범위를 쓴다.
  - iOS(CS2): `ScheduleShiftService`(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift`)가 범위 밖 문자열을 쓰려 하면 새 검증 오류로 던진다. `canStep`과 Confirm(`parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:21`)은 과거와 같이 다룬다. 날짜 선택기(`parentodo-ios/Parentodo/Sources/Views/Main/ScheduleEditComponents.swift:61`)에 범위를 준다. 오류 코드와 문구는 `parentodo-ios/Parentodo/Sources/Repositories/TodoMutationOperationFailure.swift`(M-SYNC SY-12)에 둔다.
- **출처**: 소유자 결정 2026-11-22(설계 검토), 위 코드 경로.
- **TLA 모델**: no(날짜가 정수 일 번호이고 범위가 없다).
- **Node 테스트**: 지금 값 고정만 있다. `functions/test/calendar-findings.test.js` › G40, G42, 그리고 SR-001의 G23(1900). 고치면 결정 값으로 바꾼다.
- **Swift 테스트**: no(아직 구현 전).
- **trace replay**: out of scope.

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
- **출처**: `functions/src/lifecycle-shift.js:210`(`invalid_existing_civil_date`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:362`(`validateWindowOrder`), Rules `parentodo-ios/firestore.rules:646`(Custom Todo `start <= end`).
- **TLA 모델**: yes(`WindowWellFormed`). 다만 초기 상태가 늘 올바르므로 저장 window가 어긋난 경우는 탐색하지 않는다.
- **Node 테스트**: yes. `functions/test/window-inclusive-end.test.js` › "a stored start-after-end window is rejected by a".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_soloShiftRejectsStartAfterEndWindowBeforeMutation. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftRejectsStartAfterEndBeforeRepositoryTransaction.
- **trace replay**: planned. seed trace에 start > end인 초기 Todo를 두고 `ok: false`를 기대한다.

### SR-012 Guide duration과 precision

- **규칙**: duration이 없으면 하루(`day`), 월 구간 `early`·`mid`·`late`는 1–10일·11–20일·21일–말일(`monthPortion`), 날짜 성분은 포함 끝 기간이며 precision은 `year` > `month` > `week`(주 성분 또는 정확히 7일) > `period` 순으로 정한다.
- **예외**: Custom Todo의 precision은 선택 종류가 정한다(SR-030).
- **결정 (2026-11-22, 번들 빈틈)**: `window_duration`의 날짜 성분은 `year`·`month`·`weekOfYear`·`day`뿐이다. 주 성분은 7일로 센다(`{weekOfYear: 2}` = 14일, 2027-03-01 시작이면 03-14 끝). `weekOfMonth`가 든 duration은 무효 규칙이며 번들 검증에서 거부한다. 지금 번들에는 둘 다 없다(89개 규칙의 duration은 `{day: N}`, `{month: 1}`, 월 구간, 없음).
- **코드 확인 전**: 번들 검증이 `weekOfMonth` duration을 거부하는지는 확인하지 않았다(oracle selfcheck "SR-012/bundle-gap"이 oracle 쪽을 고정한다).
- **출처**: `functions/src/lifecycle-dates.js:29`(`resolveMonthPortion`), `functions/src/lifecycle-dates.js:90`(`precisionForWindowDuration`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:58`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:194`(`derivePrecision`).
- **TLA 모델**: no. Guide duration은 상수 `<<0, 6, 27>>`이고 Guide window에는 월 구간이 없다(월 구간은 selection pass에만 있다, SR-030).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "calendar components clamp January 31 and preserve leap-day behavior".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleResolverDistanceTests.swift` › sevenDaysIsWeek, tenDaysIsPeriod, portionLateIsMonthPortion. `parentodo-ios/ParentodoTests/ScheduleResolverInvariantTests.swift` › monthPortionLateFebruaryLeap.
- **trace replay**: out of scope. trace에는 규칙과 anchor가 없다.

### SR-013 target 정렬은 base 당일을 포함한 다음 일치일이다

- **규칙**: 규칙에 `target`(일·월, `weekOfMonth`)이 있으면 `anchor + distance` 당일을 포함해 그 뒤 첫 일치일을 시작으로 쓰고, 그 달에 없는 일(31일 등)은 다음 달 1일로, `weekOfMonth`는 월요일 시작 주로 해석한다.
- **예외**: 없음.
- **결정 (2026-11-22, 설계 검토와 번들 빈틈)**: target은 `{day: d}` 또는 `{weekOfMonth: w}` 하나다. `{month: m}` target(규칙 문장의 "월")은 무효 규칙이며 번들 검증에서 거부한다(지금 번들에는 없다). `weekOfMonth`의 주는 그 달 안으로 자른다: 1주차는 1일이 든 부분 주이므로 그 달 1일에 시작하고, 앞 달 날짜는 "일치일"이 아니다. 예: base 2029-01-28, 2월 1주차 → **2029-02-01**(2029-01-29가 아니다). 그 달에 없는 주(6주차 등)는 그 주가 있는 다음 달로 간다.
- **코드 확인 전**: 1주차 자르기와 `{month}` target 거부는 코드에서 확인하지 않았다. base가 target 주 안일 때 한 달 건너뛰는 결함은 M-GUIDE 설계 F11의 범위다. oracle의 `weekOfMonth` 규칙 2개 행(O8)이 Node·iOS oracle 테스트(6·7단계)에서 값을 비교한다.
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "영향과 구현 순서" 5, `functions/src/lifecycle-dates.js:48`(`nextMatchingDay`), `functions/src/lifecycle-dates.js:69`(`nextWeekOfMonthStart`), `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver+Resolution.swift:43`(`alignedStart`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:102`(`firstWeekday = 2`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/guide-window-fixture.test.js` › "server window matches the iOS creation path".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_targetRuleBaselineMatchesTheServer. `parentodo-ios/ParentodoTests/ScheduleResolverResolveTests.swift` › targetWithWeekOfMonth.
- **trace replay**: out of scope(규칙 없음).

### SR-014 월 덧셈은 말일에서 잘린다

- **규칙**: 연·월 성분을 먼저 더하고 일이 그 달에 없으면 말일로 자른 뒤 주(×7)와 일을 더한다(1월 31일 + 1개월 = 2월 28일 또는 29일).
- **예외**: 없음. 같은 offset을 두 번 적용하면 한 번에 두 달을 더한 결과와 다를 수 있다(SR-041).
- **결정 (2026-11-22, 설계 검토)**: 연과 월을 함께 더한 뒤 한 번만 자른다(단일 clamp). 규칙 문장이 계약이고, 성분마다 따로 자르는 계산은 결함이다. 예: 2028-02-29 + {1년, 1개월} = 2029-03-29, 2028-02-29 + {−1년, 1개월} = 2027-03-29.
- **코드 미반영**: iOS(CS3, M-GUIDE GS3와 같은 변경): `applyingAsSingleTodoOffset`(`parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:172`)은 Foundation `date(byAdding:)`로 성분마다 잘라 2029-03-28을 낸다(호스트 probe 값, 시뮬레이터 미확인). `ScheduleShiftReplay.addCalendar`(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift`)에 맡겨야 한다. Node `addCalendarComponents`(`functions/src/lifecycle-dates.js:249`)는 이미 결정과 같다. 지금 화면 스테퍼는 연 성분을 만들지 않으므로, 다른 클라이언트가 저장한 연 offset이나 callable 직접 호출에서만 생긴다.
- **출처**: `docs/data-model-decisions.md` §2.1 "Shift 연산자 시맨틱", `functions/src/lifecycle-dates.js:249`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:97`(`addCalendar`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:172`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "calendar components clamp January 31 and preserve leap-day behavior".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DataModelSchedulePolicyTests.swift` › dateComponentsClampMonthAndYearBoundaries.
- **trace replay**: out of scope. trace delta는 일 단위다. 4단계 무작위 비교에서 월 offset을 다룬다.

### SR-015 기한 지남은 pending이고 끝이 오늘보다 이전인 Todo다

- **규칙**: `status == pending && window_end < today`(문자열 비교)이면 기한 지남이며, Rescheduling 패널은 이 Todo에 홈 필터를 적용한 목록이다.
- **예외**: done·skipped·archived는 대상이 아니다. anchor 재계산의 영향을 받았다는 이유만으로는 패널에 들어가지 않는다. 홈 필터가 숨긴 Todo는 기한이 지나도 패널에 보이지 않는다.
- **출처**: `docs/data-model-decisions.md` §2.3 "결정", `docs/policies/domain/firestore-data-model-contract.md` "Indexes", `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-user-scenarios.md`(보관, :10), `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-review-summary.md`(보관, :10), `parentodo-ios/Parentodo/Sources/Models/OverduePendingTodoQuery.swift:12`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycle.swift:247`(`rescheduleItems`).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoRepositoryOverdueQueryTests.swift` › queryFiltersStatusAndWindowEndBoundary. `parentodo-ios/ParentodoTests/ScheduleRescheduleViewModelContractTests.swift` › sharedRescheduleDerivationMatchesOverdueQueryContract.
- **trace replay**: out of scope(읽기 쿼리).

## C. anchor

> **v1 보류 (2026-12-03):** 신규 Guide Todo는 v1에 도달 경로가 없다. 이 절의 규칙은 이미 있는 legacy Guide Todo의 anchor 재계산과 이동에 적용된다. SR-029처럼 Guide 추가 시점을 다루는 규칙은 v1에 호출 경로가 없다.

### SR-020 anchor 종류와 출처

- **규칙**: anchor는 `birth_date`·`due_date`(Member의 `birth_civil_date`), `school_entry_date`·`wedding_date`(Guide 구독의 `anchor.date`, 종류가 같을 때만) 넷이다.
- **예외**: 구독 `anchor_backfill == "conflict"`이면 서버는 anchor를 모르는 것으로 본다. iOS `civilNoonAnchor`는 conflict를 보지 않지만, 이동 전에 conflict 구독을 따로 거부한다(SR-022).
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md`, `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:5`, `parentodo-ios/Parentodo/Sources/Models/GuideAnchor.swift:86`, `functions/src/lifecycle-dates.js:152`(`guideAnchorCivilDate`).
- **TLA 모델**: wrong. anchor가 상수 `<<0, 0, 0>>`이고, `AnchorContained`는 "이동 없는 window는 anchor를 포함한다"고 하지만 실제 규칙은 대부분 `distance`로 anchor에서 떨어진 window를 만든다.
- **Node 테스트**: yes. `functions/test/civil-guide-anchor.test.js` › "Guide anchors resolve from the Member's civil birth date or the subscription anchor only".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideCivilAnchorTests.swift` › anchorResolution.
- **trace replay**: out of scope. trace에 anchor가 없다. FM 레인이 anchor를 모델에 넣으면 trace 형식 확장이 필요하다.

### SR-021 anchor는 civil 날짜로 저장한다

- **규칙**: 출생일은 Member `birth_civil_date`(`YYYY-MM-DD`)로, 입학일 anchor는 구독의 `anchor: {kind, date, school_system, entry_year}`로 저장하고, 생성 날짜는 기기 시간대의 그날이다.
- **예외**: 기존 `birth_date` Timestamp는 선택한 날의 UTC 정오로 계속 쓴다.
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "결정(제안)", `parentodo-ios/Parentodo/Sources/Models/GuideAnchor.swift:21`, `parentodo-ios/Parentodo/Sources/Models/GuideAnchor.swift:105`(`MemberBirthDate.fields`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/civil-guide-anchor.test.js` › "F1a: a Seoul birth-date edit recalculates from the civil birth day, not the Timestamp's UTC day".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideCivilAnchorPersistenceTests.swift` › subscriptionDocumentStoresAnchor.
- **trace replay**: out of scope.

### SR-022 anchor를 모르는 Guide Todo는 저장된 window에서 이동한다

- **규칙**: 구독 anchor나 `birth_civil_date`가 없는 Guide Todo는 이동을 거부하지 않고 저장된 window를 요청한 만큼 옮기며 offset은 `relativeOffset`에 더하고, `anchor_backfill: "conflict"` 구독의 Todo만 이동을 거부한다.
- **예외**: 서버 거부 코드는 `guide_anchor_conflict`, iOS는 `ErrorText.shiftAnchorNeedsReview`다. 서버 callable 오류 매핑에 이 코드가 없어 클라이언트에는 `internal`로 간다(SR-083).
- **낡은 서술**: 다섯 문서가 "anchor를 해석하지 못하면 이동을 거부한다"고 적는다. 대체 출처는 ADR 0002:76과 이 규칙이다(S-01).
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "anchor를 아직 모르는 Todo의 이동", `functions/src/lifecycle-shift.js:97`(`anchorConflictTodoIds`), `functions/src/chain-shift.js:192`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleAnchor.swift:36`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:262`, `functions/test/fixtures/anchored-guide-shift.json`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "ADR 0002: only a backfill conflict subscription refuses a shift, not an anchor that is not known yet". `functions/test/anchored-guide-shift.test.js` › "shift of an anchored Guide Todo".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideShiftUnknownAnchorTests.swift` › chainShift, soloShift, conflictRefused.
- **trace replay**: planned. trace에는 anchor가 없으므로 replay는 전부 이 경로(저장 window + delta)를 탄다.

### SR-023 anchor를 알면 window를 anchor에서 다시 계산한다

- **규칙**: anchor를 알고 저장된 window가 "anchor + 규칙 + 저장 offset" 재계산과 시작일이 같으면, 이동 결과 window는 저장 window + delta가 아니라 `resolveWindow(anchor, rule, 합산 offset)`이다.
- **예외**: 재계산 시작일이 저장 시작일과 다르면(옛 base-month 정렬, civil anchor 이전 데이터) 저장 window에서 옮긴다. 저장 intent가 pinned면 늘 재계산한다(SR-051 bridge).
- **결정 (2026-11-22, G36)**: anchor를 아는 Guide Todo를 월·연으로 옮기면 규칙과 합산 offset으로 window를 다시 계산한다. 시작은 정렬된 baseline 시작 + 합산 offset(SR-014 단일 clamp)이고, 끝은 그 시작에 규칙의 `window_duration`을 적용한 포함 끝(SR-010)이다. SR-042의 월말 늘어남은 쓰지 않으므로 하루짜리는 하루로 남는다. 예: 2027-02-28 하루짜리 + 1개월 → **2027-03-28..03-28**, 2028-02-29 + {1년, 1개월} → **2029-03-29..03-29**(G36), 2027-04-30 + 1개월 → **2027-05-30..05-30**. 1월 31일 + 1개월은 전과 같이 2월 28일 하루다.
- **결정 (2026-11-25, 소유자, G36 옆)**: anchor를 아는 Guide Todo를 일·주로 옮기면 일수를 유지한다. 양끝을 같은 일수만큼 옮긴다. 예(golden G47): `{month: 1}` duration의 baseline 2027-01-30..02-27 + 1일 → **2027-01-31..02-28**. 서버와 iOS는 이미 이렇게 한다. 이 결정은 이전 oracle의 기술 판단(끝을 일 이동에서도 규칙 duration에서 다시 구해 01-31..02-27)을 대신한다.
- **세부 (oracle의 기술 판단)**: 합산 offset에 연·월 성분과 일·주 성분이 함께 있으면, 연·월 성분으로 G36대로 다시 계산한 뒤 일·주 성분(주는 7일)을 양끝에 더한다. 월 구간의 SR-043과 같은 순서다. 시작은 그대로 baseline 시작 + 합산 offset(SR-014)이다. pinned bridge(SR-051)의 일 offset과 출생일 재계산(SR-024)의 relativeOffset에도 같은 규칙을 쓴다.
- **코드 미반영(추정)**: ADR 0001 §5는 서버 `resolveWindow`의 delta에도 SR-042를 쓴다고 적으므로, 서버는 위 예에서 끝을 월말까지 늘릴 것으로 본다(G36의 시작 2029-03-29만 측정됨). 끝 값은 oracle 6단계 Node 테스트(goldens G36, O8)가 처음 확인한다. iOS는 G36 시작부터 다르다(F-1, 2029-03-28).
- **끝 날짜**: 규칙에 `window_duration`이 없으면 재계산 window는 새 시작일 하루(start..start)다. 서버 `resolveWindow`와 iOS `ScheduleShiftReplay.window`가 같다(달력 oracle F-6의 duration 없는 부분, 2026-11-25, `fix/ios-custom-month-shift`). duration이 있는 규칙의 끝은 아직 `(baseline 끝 + 1일) + offset − 1일`이다. 서버와 iOS는 같고, 소유자 결정 G36(새 시작일 + 규칙 duration)과는 다르다. 서버와 iOS를 함께 바꾸는 레인으로 원장에 남아 있다.
- **출처**: `functions/src/lifecycle-shift.js:88`(`replaysStoredWindow`), `functions/src/lifecycle-shift.js:272`, `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:217`(`applyShiftWindow`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:239`.
- **TLA 모델**: no. 모델에는 규칙 재계산 경로가 없다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: two month shifts keep the summed offset as the source of truth", "pin: month shifts cancel back to the anchor window". `functions/test/civil-guide-anchor.test.js` › "F12: shifting a US kindergarten Todo by one day replays from the subscription anchor".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_twoMonthShiftsReplayTheSummedOffset, test_monthShiftsCancelBackToTheAnchorWindow. `parentodo-ios/ParentodoTests/GuideCivilAnchorTests.swift` › kindergartenShift. `parentodo-ios/ParentodoTests/CivilMonthVectorTests.swift` › anchoredRows(서버 `resolveWindow`에서 만든 120행).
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
  - 재계산을 Activity `.memberAnchorRecalculated`로 남기던 설계(`docs/data-model-decisions.md` :350)는 D-22가 Activity를 없애면서 사라졌다. `functions/src`와 iOS Sources에 이 이름이 없다.
- **출처**: `docs/data-model-decisions.md` §2.2 "결정", "재계산 가시화", `docs/adr/0002-civil-guide-anchor-on-subscription.md` "결정(제안)"(:52), `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary.md`(보관, :102-103), `docs/figma-sync/decisions/D-22-remove-activity-tab.md`, `functions/src/lifecycle.js:47`(`planMemberAnchorRecalculation`), `functions/src/lifecycle-dates.js:183`(`memberAnchorRecalculationGate`), `functions/src/lifecycle-dates.js:194`(backfill), `functions/src/lifecycle-shift.js:265`(bridge).
- **TLA 모델**: wrong. `Resolve` 동작은 intent를 `none`으로 되돌리고 done Todo에도 일어난다. §2.2는 Δ 유지, 종료 상태 불변이다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "member anchor recalculation updates only affected member pending todos". `functions/test/civil-guide-anchor.test.js` › "recalculation runs only on a civil birth-date change".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideCivilAnchorPersistenceTests.swift` › birthDateUpdate.
- **trace replay**: out of scope. trace 계약에 재계산 동작이 없다.

### SR-025 출생 연도가 바뀌면 입학일 anchor도 같은 햇수만큼 옮긴다

- **규칙**: 입학일 anchor는 새 출생 연도와 옛 출생 연도의 차이만큼 연도를 옮기고, 사용자가 고른 입학 연도 보정은 유지한다.
- **예외**: 연도 차이가 0이면 그대로 둔다. conflict 구독은 건너뛴다.
- **결정 (2026-11-22, 번들 빈틈)**: 2월 29일 입학일 anchor는 단일 clamp를 쓴다. 입학일이 없는 해(평년)에서는 그 달 말일(2월 28일)로 한 번만 자르고, 옮길 때는 학제의 입학일(2월 29일)에서 다시 자른다. 예: 입학일 2/29, 출생 2020 → 2027-02-28, 출생 2021 → 2028-02-29. 2028-02-29에서 출생 연도 +1 → 2029-02-28, 다시 −1 → 2028-02-29(02-28로 굳지 않는다). 지금 문서화된 학제(3/1, 9/1, 4/1)에는 2월 29일이 없다.
- **코드 확인 전**: 학제 입학일이 2월 29일인 경우를 코드에서 확인하지 않았다(그런 번들이 없다).
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` 선택지 1, `functions/src/lifecycle-dates.js:198`, `functions/src/lifecycle-dates.js:206`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/civil-guide-anchor.test.js` › "a birth-year change moves a school-entry anchor by the same years and keeps the user's adjustment".
- **Swift 테스트**: no.
- **trace replay**: out of scope.

### SR-026 Guide 업그레이드는 구독 anchor에서 window를 다시 만든다

- **규칙**: Guide 업그레이드는 구독 anchor(또는 `birth_civil_date`)에서 window를 다시 만들고, anchor를 모르는 구독은 대상에서 뺀다.
- **규칙 (owner 2026-11-25, formal 발견 F10, GR-07)**: 구독 해제된 구독(`active: false` 또는 `unsubscribed_at`이 있음)도 대상에서 뺀다. 업그레이드는 그 구독과 Todo에 아무것도 쓰지 않고, 구독은 이전 버전에 남는다. 다시 추가하면 다음 버전이 배포될 때까지 이전 버전이다(Q-F17a와 같다). 앱의 업그레이드 요청도 오류 없이 할 일 없음으로 끝나고, 새 오류 코드는 없다. 구독 해제된 구독 하나가 다른 가족의 업그레이드를 막지 않는다.
- **예외**: §2.2의 "pinned와 종료 상태는 불변"을 따른다.
- **결정 (2026-11-22, O-2)**: 사용자가 보관(archive)했고 purge로 지워진 Guide Todo는 재구독이나 업그레이드에서 window가 아직 끝나지 않았으면 pending으로 다시 생길 수 있다. 묘비(tombstone)는 두지 않는다. window가 이미 끝난 항목은 Q-11·SR-029대로 만들지 않는다.
- **코드 확인 전**: 이 결정은 묘비를 만들지 않는다는 것이므로 새 코드가 필요 없다고 본다. 재생성 경로는 M-GUIDE 설계의 범위에서 확인한다.
- **출처**: `docs/adr/0002-civil-guide-anchor-on-subscription.md` "영향과 구현 순서" 3, `functions/src/lifecycle-dates.js:175`(`subscriptionsWithGuideAnchor`).
- **TLA 모델**: no.
- **코드 반영 (2026-11-25, 레인 fix/guide-codetoday, formal 발견 F4·F4b, 리뷰 r2 Round 4)**: 업그레이드의 마지막 단계(finalize)는 각 Todo를 그 트랜잭션 안에서 다시 읽고, 단계 표시(`pending_generation`)나 계획 때의 상태가 아니라 그때의 Todo와 대상 버전만으로 정한다(`functions/src/guide-upgrade-finalize.js` `finalizeGuideUpgradeTodo`). 규칙은 하나다. (1) 그때 pending인 Todo는 계획 함수 `planCriticalGuideUpgrade`로 다시 계획한다: 항목이 있으면 새 규칙과 anchor로 지금의 상대 이동 offset을 지켜 window를 다시 만들고, 항목이 없으면 시스템이 보관한다. 고정된 Todo는 계획이 없다(§2.2). (2) 추가 자리(문서 없음, 숨은 단계 문서, 앞선 업그레이드가 없앤 항목으로 시스템이 보관해 구독 연결이 끊긴 Todo)에는 이 호출이 계획한 추가를 쓴다. 연결이 끊긴 Todo를 부모가 되살렸으면(pending) (1)로 다시 계획하고, 완료·건너뜀·부모 보관이면 건드리지 않는다. 이미 끝난 항목은 계획에서 빠진다(GR-06c). (3) 그 밖의 Todo(완료·건너뜀·부모나 멤버 cascade가 보관·삭제됨)는 단계 표시만 지우고, 추가되지 않은 숨은 문서는 지운다. 추가 단계 표시만으로 구독에 다시 연결된 보관 Todo에서 그 표시를 지울 때는(이 호출이 추가를 쓰지 않음: 더 새 버전, 끝난 항목, 구독 해제) 연결도 끊어, 다음 업그레이드가 그 항목을 다시 추가할 수 있게 한다(리뷰 r3). 다른 operation(더 낮은 버전의 끊긴 호출)의 단계 표시가 남은 Todo도 대상이 되어 같은 규칙으로 정리된다. 사례표와 각 행의 테스트는 `functions/test/dmv2-emulator.integration.test.js` "guide upgrade case table"에 있다. F10: 업그레이드는 대상 구독을 고를 때 구독 해제된 구독을 뺀다(`functions/src/guide-upgrade-apply.js` `applyCriticalGuideUpgrade`).
- **Node 테스트**: yes. `functions/test/civil-guide-anchor.test.js` › "a Guide upgrade regenerates school-entry windows from the subscription anchor", "a Guide upgrade leaves out subscriptions whose anchor is unknown". `functions/test/dmv2-emulator.integration.test.js` › "F4 (SR-026, §2.2)"(호출 도중 완료·고정·없어진 항목 완료), "F4b (SR-026)"(재실행 전 상대 이동), "F4 resume (review 2026-11-25)"(재실행이 보관된 Todo를 다시 추가), "guide upgrade case table"(66행), "F10 (GR-07, owner 2026-11-25)"(가족 전체 트리거, 앱 업그레이드 요청).
- **Swift 테스트**: no.
- **trace replay**: out of scope.

### SR-027 배타 끝으로 만든 Guide Todo는 생성 시 하루 당긴다

- **규칙**: 이동 없는 Guide Todo가 배타 끝(`end == start + duration`)으로 만들어지면 `onTodoCreated` 트리거가 생성 스냅샷의 `updateTime`을 전제 조건으로 걸고 끝을 하루 당긴다.
- **예외**: pinned, 월 구간, 하루짜리, Custom Todo, 이동된 window는 건드리지 않는다. 스냅샷 뒤에 다른 쓰기가 있어 전제 조건이 실패하면 문서를 다시 읽고, window가 생성 때와 같고 여전히 배타 끝이면 상태가 바뀌었더라도(완료 등) 끝을 당긴다. 그 쓰기 시각은 다시 읽은 시각이다. 사용자가 옮기거나 고정한 window는 건드리지 않는다(F15, 소유자 결정 2026-11-23).
- **출처**: `docs/adr/0001-guide-window-end-inclusive.md` "과도기", `functions/src/guide-window-end.js:36`, `functions/src/guide-window-end.js:54`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/guide-window-end.test.js` › "an old client's 8-day Guide week is classified exclusive and fixed to 7 days", "a pinned Guide window is reported and never rewritten, whatever its end", "F15" 네 개(옮긴 window, 고정한 window, 상태가 바뀐 Todo, 다시 읽은 시각).
- **Swift 테스트**: no(서버 트리거).
- **trace replay**: out of scope.

### SR-028 규칙이나 `anchor_offset`이 있는 Todo는 `anchor_ref`가 있어야 한다

- **규칙**: `schedule_rule`이나 `anchor_offset`이 있으면 `anchor_ref`(`owner_member_id`, `kind`)가 있어야 하고, 둘 다 없으면 `shift_intent`는 pinned여야 한다.
- **예외**: Custom Todo는 셋 다 `null`이고 pinned다(SR-070). Guide Todo 문서는 Rules가 `anchor_ref`를 늘 요구한다.
- **출처**: `docs/data-model-decisions.md` §2.1 "스케줄 소스 불변식"(:141-145), §4.2 Rule 2(:2899-2905), `parentodo-ios/firestore.rules:286`(`validTodo`), `parentodo-ios/firestore.rules:352`(`validGuideTodoFields`), `parentodo-ios/Parentodo/Sources/Models/DataModelPolicy+Persistence.swift:83`(`anchorDrivenTodoRequiresAnchorRef`).
- **TLA 모델**: no.
- **Node 테스트**: no(Rules 테스트는 에뮬레이터 스위트 몫이다).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DataModelPolicyTests.swift` › todoPersistenceValidatorCoreInvariants.
- **trace replay**: out of scope(문서 형식).

### SR-029 Guide 추가는 오늘 이전에 끝나는 항목을 만들지 않는다 (결정)

- **규칙**: Guide를 추가하면 `window_end < today`인 항목은 Todo로 만들지 않는다(오늘 끝나는 항목은 만든다). 화면의 "지난 항목" 표시와 저장 개수도 같은 기준을 쓴다.
- **예외**: 없음. 화면 문구 `content.assignment.past_items_skipped`("Todos whose dates have already passed will not be added.", `parentodo-ios/Parentodo/Sources/Views/Contents/GuideChildSelectionView.swift:186`), Figma 흐름(`docs/figma-sync/baseline-2026-11-15.md` :195), `docs/data-model-implementation-gap-report.md` MI-09(:338-344)는 이 규칙과 같다.
- **결정 (2026-11-22, Q-11)**: 지난 항목은 만들지 않는다. 기준은 `window_end < today`다. 저장 개수 표시도 이 기준에 맞춘다.
- **코드 반영 (2026-11-22, 레인 decided-uncovered)**: 코드가 결정과 같다.
  - 생성: `FamilyDataStore.createFromGuide`(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+GuideCreation.swift`)가 `GuideCreationItems.unended`(`parentodo-ios/Parentodo/Sources/Models/GuideCreationItems.swift`)로 `window_end < today`인 항목을 빼고 저장소에 넘긴다. 남는 항목이 없으면 아무것도 보내지 않고 오류 없이 끝난다(온보딩 `OnboardingFlowViewModel`도 이 함수를 부르므로, 모든 항목이 끝난 Guide 때문에 온보딩이 멈추지 않는다). 두 호출자(`GuideDetailView.saveGuide`, 온보딩)는 모두 이 store 함수를 거친다. 저장소 payload(`guideCreatePayload`)와 배출은 넘겨받은 항목만 쓰고, Rules(`parentodo-ios/firestore.rules:801`)는 `todo_creates`가 비지 않았는지와 첫 항목만 본다.
  - 화면: `GuideDetailView`의 "지난 항목"과 저장 개수(`futureItemCount`)가 같은 `GuideCreationItems.hasEnded`(window 끝 기준)를 쓴다. 기준 today는 store 시계(`FamilyDataStore.clock`)라서 `createFromGuide`가 거르는 기준과 같다. `GuideAssignmentView`는 모든 항목이 끝났으면 저장을 막는다.
  - **today는 보내는 시점의 기기 today다(결정 Q-11, 3차 수정)**: 오프라인으로 큐에 있던 Guide 추가는 큐에 넣은 날이 아니라 배출(보내는) 날의 기기 today로 다시 거른다. `TodoMutationQueueRepository.drainGuideCreate`가 `operationDrainDate().isoDateString`을 `makeGuideOperationTransactionBlock(operationRef:familyRef:today:)`에 넘기고, 트랜잭션 context(`TodoRepositoryGuidesOperation+Feature.swift`)가 `GuideCreationItems.unended(payload.todoCreates, today:)`로 남은 항목만 쓴다. 남는 항목이 없으면 구독도 Todo도 쓰지 않고 operation만 승인(ack)해 큐를 막지 않는다. 배출 시계는 `TodoRepository.operationDrainClock`(nil이면 기기 시계)이다.
  - **투영**: Home이 큐에 있거나 승인된 Guide 추가의 Todo를 미리 보이는 투영(`FamilyDataStoreActor.mergedTodos`)도 store 시계의 today로 같은 필터를 쓴다. 그래서 배출에서 빠진 항목이 Home에 유령으로 남지 않는다. 남은 경계: 기기 시계가 하루 넘게 뒤로 가면 빠진 항목이 그날이 지날 때까지 다시 보일 수 있다(코드 읽기로 추정, 테스트 없음).
  - **Rules 확인**: Guide 추가 operation의 create 규칙은 `todo_creates[0]`만 본다(`parentodo-ios/firestore.rules`). 배출 commit이 `todo_creates[0]`을 빼고 나머지만 쓰는 경우와, 구독 없이 승인만 하는 경우가 모두 허용되는 것을 에뮬레이터로 확인했다(`scripts/verify/rules-test-operation-drains.js`). 그래서 이 수정에는 배포 순서 제약이 없다.
- **Guide 업그레이드 (코드 반영, 2026-11-24, 레인 fix/guide-upgrade-104 F16)**: Q-11 결정은 Guide 업그레이드에도 적용된다. 업그레이드는 `window_end < today`인 새 항목을 Todo로 만들지 않는다(오늘 끝나는 항목은 만든다).
  - 코드: `functions/src/guide-upgrade-apply.js` `applyCriticalGuideUpgrade`가 새 항목을 만들기 전에 끝난 항목을 뺀다. 이어서 하는 업그레이드도 그 실행의 today로 다시 판단한다. 숨긴 채 준비해 둔 항목이 그 사이에 끝났으면 빼고, 이 업그레이드가 만든 숨긴 문서는 지운다.
  - **today는 앱의 civil today다(소유자 결정 2026-11-24, Q-03 규칙)**: `upgradeGuide` 요청은 보내는 시점의 기기 civil today(`today`, `YYYY-MM-DD`)를 싣는다(`parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIRequests.swift` `upgradeGuideResult`). 서버는 그 값이 서버 UTC 날짜 ±1일 안일 때만 받고, 아니면 요청을 `invalid-argument`로 거부한다(`functions/src/client-civil-today.js` `acceptedClientCivilToday`). 형식이 틀린 값(`null` 포함)도 거부한다. 이동(SR-006)은 2026-11-25부터 이 함수를 쓰지 않는다. 서버가 평가하는 순간에 요청의 기기 시간대로 날짜를 구한다(`shiftCivilToday`).
  - **`today`가 없는 요청 (전환 규칙, 소유자 결정 2026-11-25)**: `today` 필드가 생기기 전의 앱은 그 필드를 보내지 않는다. 서버는 `today`가 없는 요청을 거부하지 않고, critical-upgrade trigger와 똑같이 UTC−12 기준 `earliestCivilToday`로 끝난 항목을 판단한다(같은 함수 `acceptedClientCivilToday`가 그 날을 돌려준다). 그래서 그 날 이미 끝난 항목은 만들지 않는다. UTC+ 가족에게는 trigger처럼 끝난 항목을 하루까지 더 만들 수 있다. 값이 있는데 형식이 틀리거나 서버 UTC 날짜 ±1일 밖이면 여전히 거부한다.
  - 서버의 critical-upgrade trigger(`functions/src/guide-upgrade-trigger.js`)에는 클라이언트 today가 없다. 그래서 trigger는 지금처럼 UTC−12 기준 `earliestCivilToday`로 판단한다. trigger는 UTC+ 가족에게 끝난 항목을 하루까지 더 만들 수 있다.
  - 테스트: `functions/test/dmv2-emulator.integration.test.js`의 "F16 (Q-03)" 두 개(KST 08:00에 어제 끝난 항목은 만들지 않는다, trigger는 바뀌지 않았다)와 "F16" 세 개, `functions/test/client-civil-today.test.js`(±1일 경계, 거부, `today` 없음은 UTC−12 날, callable 거부), `functions/test/dmv2-emulator.integration.test.js`의 "Q-03 transition"(`today` 없는 callable 요청이 UTC−12 날로 업그레이드된다), `parentodo-ios/ParentodoTests/TodoLifecycleRequestContractTests.swift`(기기 today를 싣는다).
  - **배포 순서 (SR-073·SR-083과 하나로 합친 순서)**: 1) Firestore Rules를 모든 데이터베이스(dev, prod)에 배포한다. 2) Cloud Functions를 배포한다. 3) 그 다음에 앱을 배포한다. 이유와 단계별 영향은 SR-083의 배포 순서에 있다. 위 전환 규칙 덕분에 Functions 배포는 앱 업데이트에 기대지 않는다. 새 서버는 `today`를 보내지 않는 이전 앱의 Guide 업그레이드도 받으므로, Functions를 앱보다 먼저 배포해도 Guide 업그레이드가 깨지지 않고, 앱을 업데이트하지 않는 설치도 계속 업그레이드된다.
- **결정 (2026-11-22, S-6)**: 모든 항목이 끝난 Guide 추가(추가할 때든, 늦은 배출 때든)는 Todo도 구독도 만들지 않고 "이 Guide의 항목이 모두 이미 끝나서 추가된 할 일이 없다"는 알림을 ko/en/ja로 보여 준다. 늦은 배출이면 다음 실행 때 보여 준다(Q-H와 같은 방식).
- **코드 반영 (2026-11-23, 레인 decided-uncovered 5차)**: 코드가 S-6 결정과 같다.
  - 기록: 추가할 때는 `FamilyDataStore.createFromGuide`가, 늦은 배출 때는 `TodoMutationQueueRepository.drainGuideCreate`가 트랜잭션 commit 뒤에(`makeGuideOperationTransactionBlock`이 "아무것도 쓰지 않음"을 돌려줄 때만) `GuideEndedNoticeLog`(`parentodo-ios/Parentodo/Sources/Store/GuideEndedNoticeLog.swift`)에 알림을 남긴다. queued가 아닌 operation(재전송)은 트랜잭션이 아무것도 하지 않으므로 알림도 없다.
  - 보관: 알림은 기기의 UserDefaults에 가족·Guide별로 하나씩 남는다(두 아이에게 같은 Guide를 추가해도 하나). 사용자가 닫을 때까지 남으므로 앱을 다시 열어도 한 번 보인다.
  - 화면: Home dialog(`HomeDialog.guideItemsEnded`, 제목 "No Todos Added" / "追加されたTodoなし" / "추가된 할 일 없음")가 Guide 제목을 넣은 문구(`home.alert.guide_items_ended.message`)를 보여 준다. Guide 제목을 넣은 것은 다음 실행 때 보이는 알림이 어느 Guide인지 알게 하려는 구현 판단이다.
  - Q-H(앱이 닫혀 있는 동안의 거부를 다음 실행 때 한 번 보여 줌)는 이 브랜치에 코드가 없다. operation 리스너는 첫 snapshot의 거부를 기준선으로 보고 알리지 않는다(`FamilyDataStore+Listeners.swift`). 그래서 S-6은 Q-H 코드를 쓰지 않고 위 기기 보관으로 같은 동작을 만든다.
- **현재 코드**: Guide를 추가하면 끝나지 않은 항목만 만든다. 오늘 끝나는 항목은 만든다.
- **출처**: 소유자 결정 2026-11-22(Q-11), `parentodo-ios/Parentodo/Sources/Models/GuideCreationItems.swift`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+GuideCreation.swift`, `parentodo-ios/Parentodo/Sources/Store/Guide/GuideService.swift:172`, `parentodo-ios/Parentodo/Sources/Views/Contents/GuideAssignmentView.swift`.
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/GuideCreationEndedItemsTests.swift` › addingAGuideSendsOnlyUnendedItems, pastMarkerUsesWindowEnd, allEndedGuideIsNotSent. `parentodo-ios/ParentodoTests/GuideEndedNoticeTests.swift`(S-6: 다시 실행해도 남고 닫으면 사라짐, 같은 Guide는 하나, 문구 3개 언어, 추가할 때 알림). `parentodo-ios/ParentodoTests/GuideCreationDrainTodayTests.swift`(투영, 큐에 넣은 날과 보내는 날이 다른 시계). `parentodo-ios/ParentodoTests/Integration/GuideCreationDrainTodayIntegrationTests.swift`(에뮬레이터: 큐에 넣은 뒤 시계를 옮겨 배출하면 끝난 항목은 쓰지 않고, 모두 끝났으면 승인만 하고 S-6 알림을 남긴다).
- **Rules 테스트**: yes. `scripts/verify/rules-test-operation-drains.js`(`todo_creates[0]` 없는 배출, 승인만 하는 배출).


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
- **코드 반영 (2026-11-25, 레인 fix/q01-client)**: `DateSelection.isSelectable`(`parentodo-ios/Parentodo/Sources/Models/DateSelection.swift`)이 구간의 window 끝을 SR-074 규칙(`DateSelection.endsBeforeToday`)으로 보고, 끝이 오늘 이전인 구간 칩은 꺼진다(`NewEditFormSections.swift`의 `.disabled`). Date 칩은 그 달에 남은 날이 있으면 켜지고, 날짜 선택기는 오늘부터 연다(`NewEditViewModel.datePickerRange`). 단 day precision Todo를 편집할 때 저장된 날이 그 달 안이면 선택기는 오늘과 저장된 날 중 이른 날부터 열어 저장될 날을 보여 준다(2026-11-28, 리드 결정). 그 사이의 다른 지난 날을 고르면 저장이 SR-074로 거부된다. 저장 검사는 그대로 `monthScope`를 쓰므로 지난 날짜로 저장된 Todo의 제목 편집은 막지 않는다. 나머지 경로는 SR-074.
- **출처**: `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift`(`monthChips`, `isSelectable`).
- **TLA 모델**: no.
- **Node 테스트**: no(클라이언트 규칙).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/DateSelectionTests.swift` › monthChipsDefaultGenerates12Months, monthChipsIgnoreAGuideRangeThatEndedBeforeThisMonth, anEndedPortionOfThisMonthIsNotSelectable. `parentodo-ios/ParentodoTests/NewEditPastWindowTests.swift` › thisMonthOffersOnlyPortionsThatEndTodayOrLater. `parentodo-ios/ParentodoTests/NewEditDatePickerStoredDayTests.swift` › thePickerShowsTheStoredPastDay, pickingAnotherPastDayInTheEditIsRefusedOnSave, createInTheSameMonthStartsThePickerAtToday, anotherMonthInTheEditStartsThePickerAtToday, anOverdueMonthPortionEditStartsThePickerAtToday.
- **trace replay**: out of scope.

### SR-033 Custom Todo의 확정 window는 서버가 정한다

- **규칙**: 서버 `resolveCustomTodoWindow`가 `selection`·`today`·`firstWeekday`로 window를 계산해 7일짜리 영수증(`customTodoReceipts/{todoId}`)에 남기고, 클라이언트는 영수증과 같은 window로만 Todo를 쓴다.
- **예외**: `selection`이 없으면 `invalid_selection`(재시도 없음, Todo는 만들어지지 않음). 단 selection 없이 7일 `week` window가 오면 SR-073의 pinned 주로 받는다. 클라이언트 미리보기를 같이 보내면 서버 결과와 같아야 한다(`invalid_selection_window`). `dueAt`은 `day` precision에서만 허용한다. 결정(Q-08)으로 늦게 배출된 This Week·Next Week 생성은 서버가 다시 계산하지 않고 고른 주의 미리보기 window를 받는다(SR-073). 그 요청에는 selection이 없고 window·precision(`week`)·today가 있다.
- **출처**: `docs/policies/domain/fuzzy-date-algorithm.md` "Custom Todo의 서버 window 계산", `docs/policies/domain/firestore-data-model-contract.md` "Custom Todo", `functions/src/custom-todos.js:68`, `functions/src/custom-todos.js:8`(`RECEIPT_TTL_MS`), `functions/src/lifecycle-selection.js:64`.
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
- **출처**: `docs/data-model-decisions.md` §2.1 "(2) 허용 필드 제약", `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:137`, `functions/src/lifecycle-shift.js:23`(`addShiftOffsets`), `functions/src/lifecycle-shift.js:133`(`validateChainIntent`), `functions/src/chain-shift.js:54`.
- **TLA 모델**: no. delta는 정수 일이다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift requires exact revision map and rejects caller-authored fields".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftRejectsUnsupportedDateComponents. `parentodo-ios/ParentodoTests/ScheduleShiftDateComponentsValidationTests.swift` › test_chainShiftRejectsTimezoneBearingDateComponentsBeforeMutation.
- **trace replay**: out of scope. trace delta는 일 단위다.

### SR-041 offset은 성분별로 합산하고 한 번에 적용한다

- **규칙**: 기존 offset과 새 delta는 성분별로 더하고, anchor를 아는 Guide Todo는 합산 offset을 baseline에 한 번만 적용하므로 같은 월 이동을 반복해도 드리프트가 없다(1월 31일 + 1개월 + 1개월 = 3월 31일).
- **예외**: anchor를 모르는 Guide Todo(SR-022)와 Custom Todo는 저장 window에 delta를 매번 적용하므로 월 이동을 반복하면 드리프트가 생긴다(1월 31일 → 2월 28일 → 3월 28일). CONFLICT C-02.
- **결정 (2026-11-22, Q-04)**: anchor를 모르는 Guide Todo의 드리프트를 받아들인다. anchor backfill이 끝나면 사라지는 과도기 동작이다. 코드는 이미 결정과 같다. Custom Todo도 시작일은 월 규칙으로 옮기므로(SR-075) 같은 드리프트가 남는다.
- **출처**: `docs/data-model-decisions.md` §2.1 "(1) DateComponents + DateComponents", `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:163`(`addingTodoSchedulingFields`), `functions/src/lifecycle-shift.js:23`, `functions/src/lifecycle-shift.js:219`(저장 window에 적용), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:231`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: a day then a month shift replays the summed components once".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_chainShiftCombinesExistingRelativeOffsetByFieldBeforePersistence. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_dayThenMonthShiftReplaysTheSummedComponentsOnce.
- **trace replay**: planned(일 단위 합산만). 월 드리프트는 4단계에서 다룬다.

### SR-042 포함 끝은 "끝 다음 날"을 옮긴 뒤 하루 뺀다

- **규칙**: 이동한 끝은 `(end + 1일) + offset − 1일`이고, 그 값이 새 시작보다 앞서면 새 시작으로 자른다.
- **예외**: 일 단위 offset에서는 `end + delta`와 같다. anchor를 아는 Guide Todo의 재계산 경로(SR-023)에는 쓰지 않는다(G36 결정): 그 경로의 끝은 연·월 성분으로 규칙 duration에서 다시 구하고, 일·주 성분은 양끝에 같은 일수를 더한다(2026-11-25 결정). 이 규칙은 anchor를 모르는 저장 경로(SR-022), pinned window(SR-052·SR-063·SR-064), 재계산 시작이 저장 시작과 다른 저장 경로 이동에 쓴다.
- **결정 (2026-11-22, Q-04 확인, 달력 oracle O-1)**: anchor를 모르는 Guide Todo(저장 경로)에서 월 이동이 월말의 짧은 window를 늘리는 것을 규칙대로 둔다. 예(G32): 2027-01-31..01-31 + 1개월 → 02-28..02-28, 다시 + 1개월 → 03-28..**03-31**. 코드는 이미 결정과 같다(서버와 iOS가 같은 규칙). Custom Todo는 이 규칙이 아니라 SR-075를 따른다.
- **출처**: `docs/adr/0001-guide-window-end-inclusive.md` "영향과 구현 순서" 5, `functions/src/lifecycle-dates.js:106`(`shiftInclusiveEnd`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:180`(`applyingAsSingleTodoOffset(toWindowEnd:shiftedStart:)`), `functions/test/fixtures/pinned-chain-shift.json`.
- **TLA 모델**: no(일 delta를 양끝에 더하는 것만 담는다. 일 단위에서는 같은 결과다).
- **Node 테스트**: yes. `functions/test/window-inclusive-end.test.js` › "a whole-month window shifted back a month into February ends on February's last day".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPinnedChainEndTests.swift` › test_chainMonthShiftOfPinnedFebruaryCoversAllOfMarch. `parentodo-ios/ParentodoTests/GuideWindowInclusiveEndTests.swift` › monthShiftKeepsMonthEnd.
- **trace replay**: planned.

### SR-043 월 구간 window의 이동

- **규칙**: 월 구간(early·mid·late) Guide window는 연·월 성분을 기준 달에 먼저 더한 뒤 구간을 다시 구하고, 일·주 성분은 양끝에 더한다(2월 late + 1개월 = 3월 21–31일).
- **예외**: anchor 재계산 경로에서만 적용된다. anchor를 모르면 저장 window에 offset을 그대로 적용한다.
- **출처**: `functions/src/lifecycle-dates.js:118`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:43`(`window(anchor:rule:offset:)`의 월 구간 분기).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "pin: a month shift keeps a month-portion window inside its portion".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_monthShiftKeepsAMonthPortionWindowInsideItsPortion.
- **trace replay**: out of scope(anchor 필요).

### SR-044 이동은 `sort_order`와 `precision`을 바꾸지 않는다

- **규칙**: 단독·연쇄 이동은 window와 intent(서버는 `anchor_offset`도)만 바꾸고 `sort_order`와 `precision`은 그대로 둔다.
- **예외**: 서버는 `anchor_offset`을 relative intent의 offset과 같게, pinned면 `null`로 쓴다.
- **출처**: `docs/data-model-decisions.md` §2.1 "sort_order 시맨틱", `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:145`, `functions/src/lifecycle-shift.js:284`, `functions/src/lifecycle-shift.js:286`.
- **TLA 모델**: yes(`sort_order`는 상수).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift drops an existing empty anchor_offset instead of re-committing it".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftSolo_preservesSubscriptionSortOrderAndMovesOnlyTarget.
- **trace replay**: planned. 어댑터가 `sortOrder`도 비교한다.

### SR-045 이동 대상은 pending이어야 한다

- **규칙**: 이동의 시작 Todo는 pending이어야 하며, 서버는 아니면 `target_not_pending`으로 거부한다.
- **예외**: 없음. Swift `shiftWithChain`, `shiftSolo`, `shiftCustomTodo`가 모두 서버와 같이 거부한다(`requirePending` → `targetNotPending`, 화면 문구 `schedule.shift.error.target_not_pending`). 시트는 이 거부를 과거 일정 거부보다 먼저 보여 준다(모델의 순서 not_pending, past_window).
- **출처**: `functions/src/chain-shift.js:174`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:107`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:194`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:257`.
- **TLA 모델**: wrong. `ShiftSolo`·`ShiftChain`에 상태 조건이 없어 done Todo도 옮긴다. (`formal/model-traces`로 다시 쓴 모델은 두 이동 모두 pending 대상만 받고 done 대상은 모델 밖에 둔다. 이 줄은 그 모델 기준으로 다시 확인하지 않았다.)
- **Node 테스트**: no(`target_not_pending`을 고정한 테스트가 없다).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftChainTargetStatusTests.swift` › test_chainShiftFromDoneTargetIsRefusedAndMovesNoSuccessor, test_chainShiftFromSkippedTargetIsRefused, test_chainShiftOfDoneCustomTodoIsRefused. `parentodo-ios/ParentodoTests/ScheduleEditChainDoneTargetTests.swift` › doneTargetDisablesChainModeAndApplyExplains. 단독: `parentodo-ios/ParentodoTests/ScheduleShiftSoloDoneTargetTests.swift` › soloShiftOfDoneGuideTargetIsRefused, customShiftOfDoneTargetIsRefused, doneGuideTargetSoloApplyExplains, doneCustomTargetIsRefusedBeforeThePastFloor.
- **trace replay**: planned. seed: done Todo를 대상으로 ShiftSolo·ShiftChain → `ok: false`.

### SR-046 이동은 대상 전체의 `updated_at` 전제 조건을 건다

- **규칙**: 이동 요청은 범위 안 모든 Todo의 `updated_at`을 정확히 담아야 하며, 하나라도 다르면 `stale_updated_at`과 충돌 ID를 돌려주고 아무것도 쓰지 않는다.
- **예외**: 시작 Todo가 첫 번째가 아니면 예전 클라이언트의 "전체 목록" 요청도 받는다.
- **출처**: `docs/data-model-decisions.md` §2.8.3, `functions/src/lifecycle-shift.js:188`, `functions/src/lifecycle-shift.js:199`, `functions/src/chain-shift.js:174`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift commit rejects stale updated_at and reports the conflicting ids", "chain shift requires exact revision map and rejects caller-authored fields".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftTransactionFailureRollsBack.
- **trace replay**: out of scope. trace에 `updated_at`이 없다. 어댑터는 매 단계 현재 `updated_at`을 넣어야 한다.

### SR-047 최소 간격 위반은 이동을 막지 않는다

- **규칙**: `min_interval_from_previous` 위반은 어떤 쓰기도 거부하지 않고 읽을 때 파생 배지로만 보인다.
- **예외**: `stale_updated_at` 거부는 유지한다(SR-046). 결정(Q-12)으로 되돌리기는 위반이 생기면 쓰기 전에 확인 dialog를 띄운다. 쓰기를 거부하지는 않는다(SR-097).
- **출처**: `docs/data-model-decisions.md` §2.3 "Min-interval 검증 모델 (Round 5)", `docs/policies/domain/firestore-data-model-contract.md` "Rules / Swift 검증 분리".
- **TLA 모델**: yes(`ViolatedNotBlocked`).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift commit permits a min-interval violation while preserving window validation".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_chainShiftAllowsIntervalViolation. `parentodo-ios/ParentodoTests/FamilyDataStoreChainShiftTransactionTests.swift` › chainShiftProceedsDespiteMinIntervalViolation.
- **trace replay**: planned.

## F. 단독 이동(solo)

### SR-050 단독 이동은 대상 하나만 바꾼다

- **규칙**: 단독 이동은 대상 Todo의 window와 intent만 바꾸고 다른 Todo는 그대로 두며, 서버 요청의 revision 목록은 대상 하나여야 한다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 3-pattern ①②, `functions/src/lifecycle-shift.js:114`, `functions/src/lifecycle-shift.js:184`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:176`.
- **TLA 모델**: yes(`SoloScopeExact`). 다만 이 불변식은 동작 식을 그대로 다시 쓴다(모델 오류 M-3).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "selectShiftScope accepts a solo target with later pending Todos".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftSolo_preservesSubscriptionSortOrderAndMovesOnlyTarget.
- **trace replay**: planned.

### SR-051 단독 relative 이동은 기존 relativeOffset에 더한다

- **규칙**: soloRelative는 intent가 none이면 `relativeOffset(Δ)`, `relativeOffset(x)`이면 `relativeOffset(x + Δ)`로 바꾸고, window는 저장 window + Δ다(anchor를 알면 SR-023).
- **예외**: 기존 intent가 pinned면 pin을 버린다. anchor를 모르면 `relativeOffset(Δ)`로 새로 시작하고, anchor를 알면 baseline 시작에서 "pinned 시작 + Δ"까지의 일수를 offset으로 쓴다(pinned bridge). bridge는 시작일만 지킨다. 끝은 baseline 기간에서 다시 나오므로, pin 기간과 baseline 기간이 다르면 끝이 움직인다(예: 9일 pin, 11일 baseline이면 끝이 +2일). Guide가 아닌 Todo는 서버에서 pinned가 된다(SR-067).
- **출처**: `docs/data-model-decisions.md` §2.3 3-pattern ①(CONFLICT C-01), `docs/plans/design/2026-11-14-guide-shift-lane-report.md`(:75), `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary.md`(보관, :91), 커밋 `d0cd4a28`, `functions/src/lifecycle-shift.js:254`, `functions/src/lifecycle-shift.js:265`(bridge), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:202`(`shiftSoloIntent`), `parentodo-ios/Parentodo/Sources/Models/DataModelSchedulePolicy.swift:254`.
- **TLA 모델**: wrong. `ShiftSolo` relative가 offset을 Δ로 바꿔 쓴다(브리프의 알려진 오류).
- **코드 미반영** (CS5, 미리보기): 일정 시트 미리보기는 그 mode가 실제로 쓸 window와 같아야 한다(SR-080 세부처럼 검사·미리보기·쓰기가 같은 window를 본다). 지금 미리보기(`shiftedStartDate`·`shiftedEndDate`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Presentation.swift:12`)는 저장 window + offset을 기기 달력으로 계산한다. pinned Guide Todo를 soloRelative로 옮기면 쓰기는 bridge로 baseline을 다시 계산하므로 둘이 다르다. 예(G35): baseline 2027-01-30..01-31, pinned +1개월(02-28..02-28) 뒤 +1일 soloRelative → 쓰기 03-01..03-02, 미리보기 03-01..03-01(코드 읽기, 미실행). 미리보기는 `shiftedRows(.soloRelative)`(`parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:45`)의 대상 줄을 읽고, mode 단계는 mode마다 다른 window를 보여야 한다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo relative shift accumulates an existing relativeOffset", "solo relative shift discards an existing pinned intent", "pin: relative shift after soloPinned restores the pinned offset into the intent".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_sequentialSoloRelativeShiftsAccumulateIntent. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_relativeShiftAfterPinnedRestoresPinnedOffset.
- **trace replay**: planned.

### SR-052 단독 pinned 이동은 이동한 window에 고정한다

- **규칙**: soloPinned는 window를 Δ만큼 옮기고(끝은 SR-042) intent를 `pinned(새 시작, 새 끝, 현재 precision)`으로 바꾸며, 서버는 `anchor_offset`을 `null`로 쓴다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 3-pattern ②, `functions/src/lifecycle-shift.js:247`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:202`.
- **TLA 모델**: yes.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo shift commits for a non-last Todo and pins a pinned mode target".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditShiftExecutionTests.swift` › soloPinnedShiftPersistsPinnedIntentAndOptimisticWindow.
- **trace replay**: planned.

### SR-053 0일 단독 이동

- **규칙**: iOS는 0일 단독 이동을 만들지 않는다(서비스가 빈 배열을 돌려주면 store가 `ErrorText.shiftModeUnavailable`로 멈추고, 시트는 변경이 없으면 Confirm을 끈다).
- **예외**: 서버 planner는 0일 offset도 받아 intent를 쓴다(none → `relativeOffset(0)`). 연쇄 이동은 Swift에서도 0일을 막지 않는다. CONFLICT C-08.
- **출처**: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:197`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:111`, `functions/src/lifecycle-shift.js:254`.
- **TLA 모델**: no(`Deltas = {1, 7}`).
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditStepAvailabilityTests.swift` › confirmNeedsChange. `parentodo-ios/ParentodoTests/ScheduleEditDatePickerTests.swift` › confirmDateSelectionZeroDelta.
- **trace replay**: planned. seed: delta 0으로 두 구현의 차이를 고정한다.

## G. 연쇄 이동(chain)

### SR-060 연쇄 후보는 같은 구독, 같은 Member의 pending Todo다

> **v1 보류 (2026-12-03):** 신규 Guide Todo는 v1에 도달 경로가 없다. 이 규칙은 이미 있는 legacy Guide Todo의 연쇄 이동에만 적용된다.

- **규칙**: 연쇄 후보는 시작 Todo와 `subscription_id`와 `subject_member_id`가 같은 pending Todo이며(iOS는 `guide_id`도 같아야 한다), done·skipped·archived는 옮기지도 않고 연쇄를 끊지도 않는다.
- **예외**: 구독이 없는 Guide Todo는 서버가 `target_not_in_scope`, iOS가 `missingSubscriptionScope`로 거부한다. Custom Todo는 서버와 iOS `shiftWithChain` 모두에서 자기 하나가 범위가 된다(SR-067).
- **출처**: `docs/data-model-decisions.md` §2.3 "Chain shift 중 done Todo 처리 (M8)", `functions/src/chain-shift.js:176`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:103`.
- **TLA 모델**: wrong. `Scope`가 상태를 보지 않아 done Todo도 옮긴다.
- **Node 테스트**: no. 후보 필터는 `commitChainShift`(Firestore 트랜잭션) 안에 있고, planner 테스트는 이미 거른 목록을 쓴다.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPastTargetTests.swift` › test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows(done Todo 포함). `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_chainScopeExcludesTodosForAnotherSubject.
- **trace replay**: planned. Node 어댑터는 `commitChainShift`의 필터와 `sortChainCandidates`를 직접 재현하거나 `selectShiftScope`에 거른 목록을 넘겨야 한다. 어댑터에 같은 필터를 다시 쓰면 그 필터는 검증되지 않는다는 점을 보고서에 적는다.

### SR-061 연쇄 순서는 (window_start, sort_order, id) 오름차순이다

- **규칙**: 후보는 `window_start` 오름차순(코드포인트), 같으면 `sort_order` 오름차순(없으면 맨 뒤), 같으면 `id` 오름차순(코드포인트, 로캘 비교 아님)으로 정렬하고, `created_at`은 쓰지 않는다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 "정렬 tie-break (후속 결정)", `functions/src/lifecycle-shift.js:57`(`sortChainCandidates`), `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:269`(`windowStartThenSortOrder`).
- **TLA 모델**: wrong. `AtOrAfter`가 같은 시작일에서 `sort_order`가 더 작은 Todo를 범위에 넣는다. 코드는 넣지 않는다. 주석은 아직 `created_at`이라고 쓴다.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain candidates order by sort_order within the same window, not createdAt", "chain candidates sort a missing sort_order last and break ties by id", "pin: chain candidate ties use codepoint id order, not locale collation".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftChainScopeTests.swift` › test_chainShiftUsesSortOrderTieBreakWithinSameWindow, test_chainShiftFallsBackToIDWhenSortOrdersAndWindowMatch. `parentodo-ios/ParentodoTests/ScheduleShiftReplayPinTests.swift` › test_chainTiesUseCodepointIDOrder.
- **trace replay**: planned.

### SR-062 연쇄 범위는 시작 Todo와 그 뒤 suffix다

- **규칙**: 연쇄 suffix는 시작 Todo 뒤에 (`window_start`, `sort_order`, `id`) 순서(SR-061)로 오는, 같은 Guide 구독의 pending Todo다. 연쇄 이동은 시작 Todo와 suffix를 같은 delta로 한 번씩 옮긴다. done Todo와 Custom Todo는 그대로 둔다.
- **세부**:
  - 앞의 후보(같은 시작일에 `sort_order`가 더 작은 것 포함)는 그대로 둔다.
  - 과거 window라고 suffix에서 빼지 않는다(SR-066).
  - 구독 ID는 `guide_id + "__" + subject_member_id`라서(`parentodo-ios/firestore.rules:625`) "같은 구독"은 같은 Guide, 같은 Member를 뜻한다. 코드가 `subject_member_id`(`functions/src/chain-shift.js:172`)와 iOS `guide_id`를 따로 보는 것은 같은 조건을 다시 확인하는 것이다.
  - skipped·archived도 옮기지 않는다(SR-060, SR-095).
  - 이 규칙으로 trace 계약의 "그 뒤 모든 todo"는 pending만 뜻한다(D-2).
- **예외**: 요청의 revision 목록이 suffix와 정확히 같아야 한다(부분 범위는 `incomplete_chain_scope`). 시작 Todo가 첫 번째가 아니면 예전 "전체 목록" 요청도 받지만 쓰는 것은 suffix뿐이다.
- **출처**: `docs/data-model-decisions.md` §2.3 "chain 대상 판정", `functions/src/lifecycle-shift.js:120`(`selectShiftScope`), `functions/src/lifecycle-shift.js:184`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:116`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:170`(`isAtOrAfterTarget`).
- **결정 (2026-11-22)**: 시작 Todo가 pending이 아니면 서버처럼(`target_not_pending`) 거부하고 아무것도 옮기지 않는다. 시작 Todo가 Custom Todo면 서버처럼 그 하나만 pinned 단독 이동으로 옮긴다(SR-067). 원문: `/Volumes/Build/Work/formal-plan-2026-11-22/owner-decisions.txt` 마지막 두 줄.
- **코드**: 결정과 같다(발견 B-1의 연쇄 쪽 해결). `ScheduleShiftService.shiftWithChain`은 offset 검사 뒤 서버(`functions/src/chain-shift.js:174`, :159)와 같은 순서로 pending 검사, Custom Todo 분기를 둔다. pending이 아닌 시작 Todo는 `ShiftValidationError.targetNotPending`으로 거부한다. 화면에서는 "이후 일정도 같이 밀기"가 꺼지고, 적용하면 그 문구를 보여 주며 쓰기는 없다. Custom Todo는 `shiftSolo` pinned와 같은 산술(포함 끝, SR-042)로 옮긴다. 화면의 Custom Todo 이동은 이동 방식 단계를 건너뛰고 지금처럼 `shiftCustomTodo`(SR-071)를 쓴다. 그래서 이 분기는 화면에서 닿지 않고, store `applyShiftWithChain`을 직접 부를 때만 쓰인다. 그 경로에는 `applyCustomShift`의 저장 전 Custom Todo 검사(`requireCommittedCustomTodo`)가 없다.
- **TLA 모델**: wrong(SR-061 tie-break, done Todo도 범위에 넣는다 M-7). `ChainScopeExact`는 동작의 범위 식을 그대로 다시 쓴다(M-3).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "selectShiftScope rejects a partial chain scope", "selectShiftScope accepts the full chronological suffix".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftWithChain_usesChronologicalScopeWithinSubscriptionAndPreservesSortOrder. `parentodo-ios/ParentodoTests/ScheduleShiftPastTargetTests.swift` › test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows. `parentodo-ios/ParentodoTests/ScheduleShiftChainTargetStatusTests.swift` › test_chainShiftFromDoneTargetIsRefusedAndMovesNoSuccessor, test_chainShiftFromSkippedTargetIsRefused, test_chainShiftOfCustomTodoMovesOnlyThatTodoAsPinned, test_chainShiftOfDoneCustomTodoIsRefused. `parentodo-ios/ParentodoTests/ScheduleEditChainDoneTargetTests.swift` › doneTargetDisablesChainModeAndApplyExplains.
- **trace replay**: planned.

### SR-063 연쇄 구성원의 intent는 세 경우로 정한다

- **규칙**: 시작 Todo를 포함한 각 구성원은 none → `relativeOffset(Δ)`, `relativeOffset(x)` → `relativeOffset(x + Δ)`, `pinned(s, e)` → `pinned(s + Δ, e')`(끝은 SR-042)이며, 시작 Todo에 대해 별도 intent 선택은 없다.
- **예외**: 서버의 Guide 아닌 한 줄 범위는 pinned가 된다(SR-067).
- **출처**: `docs/data-model-decisions.md` §2.3 "패턴 ③ 본인 intent 확정 (Round 5)", `functions/src/lifecycle-shift.js:37`(`shiftedIntentForExisting`), `functions/src/lifecycle-shift.js:259`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:289`(`shiftChainIntent`).
- **TLA 모델**: yes. 다만 `ChainIntentRule`은 `ChainIntent` 식을 그대로 다시 쓴다(M-3).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "chain shift keeps a pinned successor pinned and moves its dates", "chain shift accumulates an existing relativeOffset".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_pinnedChainShiftMovesPinnedWindowByDelta, test_chainShiftCombinesExistingRelativeOffsetByFieldBeforePersistence.
- **trace replay**: planned.

### SR-064 pinned 구성원의 window는 이동한 pin이다

- **규칙**: 연쇄 안의 pinned Todo는 pin 시작·끝을 같은 규칙으로 옮기고, window는 이동한 pin과 같다.
- **예외**: 없음.
- **출처**: `docs/adr/0001-guide-window-end-inclusive.md` "영향과 구현 순서" 5, `functions/src/lifecycle-shift.js:43`, `functions/test/fixtures/pinned-chain-shift.json`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:295`.
- **TLA 모델**: yes(일 delta).
- **Node 테스트**: yes. `functions/test/window-inclusive-end.test.js` › "chain shift of a pinned Todo".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPinnedChainEndTests.swift` › test_chainMonthShiftOfPinnedSingleDayClampsToShiftedStart, test_chainDayShiftOfPinnedWeekMovesBothEnds.
- **trace replay**: planned.

### SR-065 서버는 "pinned 연쇄" 요청을 거부한다 (결정, 코드 반영)

- **결정 (2026-11-22, Q-05)**: "이것만 고정 + 이후 일정도 같이 밀기" 조합은 만들지 않는다. 서버는 `mode: "chain"`에 pinned `chainIntent`가 온 요청을 거부한다.
- **코드 반영 (2026-11-25, issue #105, 레인 fix/server-pinned-chain-105)**: `chainShiftRequestFields`(`functions/src/chain-shift.js:52-53`)는 `mode == "chain"`이고 `chainIntent.kind == "pinned"`이면 `invalid_chain_intent`로 거부하고, callable은 이를 invalid-argument로 매핑한다(`functions/src/index-todos.js:77`). Todo를 읽기 전 요청 경계에서 거부하므로 `target_not_pending`·`window_end_before_today`보다 먼저 나온다. `planChainShiftCommit`(`functions/src/lifecycle-shift.js`)에는 같은 검사를 두지 않았다. 서버에서 그 planner를 부르는 곳은 `commitChainShift` 하나이고, 항상 `chainShiftRequestFields`를 먼저 거친다. 단독 pinned(`mode: "soloPinned"`)는 계속 받는다.
- **바뀌기 전 동작**: 서버 planner는 `mode: "chain"`과 pinned `chainIntent`(명시 window)를 받으면 시작 Todo만 그 window로 옮기고, 뒤 Todo는 window를 그대로 둔 채 intent만 현재 window의 pinned로 바꿨다.
- **예외**: iOS는 이 요청을 보내지 않는다. 내구 `scheduleShift` 큐 ABI는 relative offset만 표현한다. 연쇄 호출은 언제나 `relativeOffset` chainIntent를 보낸다(`TodoLifecycleRequestContractTests`). 그래서 Swift trace replay와 상태 그래프 replay는 pinned 연쇄 단계를 구동하지 않고 상태를 그대로 둔다(`FormalTraceReplayTests.pinnedChainRefusal`, `FormalGraphSwiftPlan`의 `pinnedChain`). 등록 없는 callable 직접 호출에서만 생긴다.
- **출처**: `functions/src/chain-shift.js:52-53`, `functions/src/chain-shift.js:95`(등록된 요청은 `relativeOffset`만 받는다), `docs/data-model-decisions.md` §2.3 "대안과 기각 이유 (Round 5)"(②+체크박스 조합은 표현 불가, §4.1 위임).
- **TLA 모델**: yes. `.agents/skills/formal-date-scheduler/FuzzyDateScheduler.tla`의 pinned `ShiftChain`은 `invalid_chain_intent`로 거부되고, `mutations.txt`의 `ShiftRefusalReason` mutation이 그 거부를 고정한다.
- **Node 테스트**: yes. `functions/test/pinned-chain-refusal.test.js` › "SR-065 (Q-05): a chain shift with a pinned chainIntent is refused with invalid_chain_intent", "a solo pinned shift and a relative chain shift are still accepted". 에뮬레이터: `functions/test/dmv2-emulator.integration.test.js` › "auth, scope, schema, stale revision rejection leaves seeded Todo unchanged"(pinned 연쇄 요청이 `INVALID_ARGUMENT`).
- **Swift 테스트**: no(도달 불가).
- **trace replay**: yes. `functions/test/formal-trace-replay.test.js`와 `functions/test/formal-state-graph-replay.test.js`의 pinned `ShiftChain` 단계가 서버에서 `invalid_chain_intent`로 거부되어 계약과 같다. 두 파일의 SR-065 known difference는 지웠다.

### SR-066 시작 Todo가 과거여도 연쇄는 시작 Todo를 포함한다

- **규칙**: 연쇄 범위를 날짜가 과거인지로 거르지 않으므로, 과거 시작 Todo를 옮기면 그 Todo와 뒤 Todo가 함께 옮겨진다.
- **예외**: 옮긴 결과의 끝이 오늘보다 이전이면 이동 전체를 거부한다(SR-080).
- **출처**: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:116`(주석).
- **TLA 모델**: no(today 없음).
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftPastTargetTests.swift` › test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows.
- **trace replay**: planned.

### SR-067 서버에서 Guide가 아닌 한 줄 범위는 pinned가 된다

- **규칙**: 서버 planner의 범위가 한 줄이고 그 Todo에 `guide_id`와 `subscription_id`가 없으면(Custom Todo), mode와 관계없이 결과 intent는 `pinned(새 window)`다.
- **예외**: 없음. iOS `shiftWithChain`도 Custom Todo 하나를 새 window의 pinned로 옮긴다(결정 2026-11-22, SR-062). iOS `shiftSolo`는 Custom Todo에 빈 배열을 돌려주고, 화면은 `shiftCustomTodo`(SR-071)를 쓴다. 이때 끝 날짜 계산은 SR-075를 따른다(서버와 iOS 모두 반영, iOS는 `ScheduleShiftService.customWindowEnd`, `fix/ios-shift-rules`).
- **출처**: `lifecycle-shift.js`의 `shiftInclusiveEnd` 호출, `functions/src/chain-shift.js:176`, `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:195`(iOS는 `guideId`가 없으면 빈 배열, CONFLICT C-09).
- **TLA 모델**: no(Custom Todo 없음).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "soloRelative on a custom Todo keeps the pinned intent", "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: yes(연쇄). `parentodo-ios/ParentodoTests/ScheduleShiftChainTargetStatusTests.swift` › test_chainShiftOfCustomTodoMovesOnlyThatTodoAsPinned(기대값은 같은 행으로 돌린 Node `planChainShiftCommit` 결과: 2027-01-31..02-02 + 1개월 → 2027-02-28..03-02, pinned). 단독은 n/a(iOS 화면은 이 경로를 쓰지 않는다).
- **trace replay**: planned. 계약의 `kind: "custom"` Todo에 ShiftSolo relative를 주면 Node는 pinned를 쓴다. 계약 규칙(relative에 더한다)과 다르다(D-1).

## H. Custom Todo

### SR-070 Custom Todo의 intent는 늘 window와 같은 pinned다

- **규칙**: Custom Todo는 `guide_id`·`subscription_id`·`schedule_rule`·`anchor_ref`·`anchor_offset`가 `null`이고, `shift_intent`는 `kind == pinned`이며 `start`·`end`·`precision`이 저장 window와 같다.
- **예외**: 없음. Rules가 강제한다.
- **출처**: `docs/policies/domain/firestore-data-model-contract.md` "Rules가 강제하는 항목" 4, `parentodo-ios/firestore.rules:646`(`validCustomTodoScheduleFields`).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleShiftServiceTests.swift` › test_shiftCustomTodoPinsManualTodoAndPreservesSortOrder. `parentodo-ios/ParentodoTests/CustomTodoDocumentReadBackTests.swift` › builtDocumentDecodesThroughRepository.
- **trace replay**: planned.

### SR-071 Custom Todo 이동은 시작일을 고르고 같은 일수만큼 끝을 옮긴다

- **규칙**: Custom Todo 이동은 새 시작일을 받아 끝을 같은 일수만큼 옮기고 intent를 새 window의 pinned로 쓰며, 서버에는 그 일수를 `soloPinned`로 보낸다.
- **예외**: 화면의 월·주 단계는 시작일에만 달력 산술을 쓰고 끝은 일수로 옮긴다(SR-075). 한 달 전체 window를 1일로 옮기면 한 달 전체를 유지한다(SR-075 예외, `ScheduleShiftService.customWindowEnd`). 저장 전 Custom Todo(아직 큐에 있는 생성)는 옮길 수 없다.
- **출처**: `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift:250`(`shiftCustomTodo`), `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:127`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:54`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "solo pinned shift of a custom Todo writes a null anchor_offset".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleEditShiftExecutionTests.swift` › confirmAppliesOneMonthShiftToCommittedCustomTodo, customShiftOnProjectedCreateReportsStillSaving. `parentodo-ios/ParentodoTests/Integration/TodoRepositoryChainShiftTransactionTests.swift` › committedCustomTodoMonthShift.
- **trace replay**: planned. Swift 어댑터는 `shiftCustomTodo`로, Node 어댑터는 `soloPinned`로 구동한다.

### SR-072 Custom Todo 편집으로 window를 바꾸면 pin도 다시 쓴다

- **규칙**: 편집 화면에서 window를 바꾸면 `shift_intent`를 같은 window의 pinned로 다시 쓰고, precision이 `day`가 아니면 `due_at`을 `null`로 비운다.
- **예외**: 결정(Q-01)으로 편집도 SR-074를 따른다. 저장된 window를 그대로 다시 쓰는 편집(제목·메모만 바꾼 편집)은 검사하지 않으므로, 이미 지난 Todo도 제목을 고칠 수 있다.
- **코드 반영 (2026-11-25, 레인 fix/q01-client)**: 폼(`NewEditViewModel.pastWindowError`)은 바뀐 window의 끝이 오늘 이전이면 저장하지 않고 `todo.lifecycle_api.error.schedule_in_past`("옮기지 않았다") 문구를 보인다. 저장소(`TodoRepository.refusesPastWindow`, `TodoRepositoryCustomTodoEdit.swift`)는 트랜잭션에서 읽은 저장 window와 다를 때만 같은 규칙으로 검사해 `windowEndsBeforeToday` → `TodoLifecycleAPIError.scheduleInPast`로 거부한다. 비교하는 today는 폼이 검사한 civil date(`TodoDetailsWindow.today`)다. 편집 화면은 prefill이 저장 window와 맞도록 연 날의 today를 유지하지만, 과거 검사·구간 칩·날짜 선택기는 store 시계(`NewEditViewModel.pastCheckDay`)를 쓰므로 자정을 넘겨 열어 둔 화면도 어제 끝난 window를 쓰지 않는다.
- **코드 미반영**: Rules(`parentodo-ios/firestore.rules:646`)는 아직 끝이 오늘 이전인 window로 바꾸는 편집을 거부하지 않는다(SR-074).
- **출처**: `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoEdit.swift`(`todoDetailsFields`, `refusesPastWindow`).
- **TLA 모델**: no.
- **Node 테스트**: no(클라이언트 트랜잭션).
- **Swift 테스트**: yes(과거 window 거부). `parentodo-ios/ParentodoTests/TodoEditTests.swift` › changedPastWindowIsRefused, unchangedOverdueWindowIsKept, refusalMapsToScheduleInPast. `parentodo-ios/ParentodoTests/NewEditPastWindowTests.swift` › editRefusesMovingTheWindowBeforeToday, editOfAnOverdueTodoStillSavesItsTitle, editMayMoveTheWindowToEndToday.
- **trace replay**: out of scope. 계약에 편집 동작이 없다.

### SR-073 큐에 있던 Custom Todo 생성은 배출하는 날에 맞춰 다시 고정한다

- **규칙**: 배출할 때 유효한 영수증이 있으면 그대로 쓰고, 없으면 month 선택은 오늘로 다시 고정하고(같은 window), today·tomorrow·날짜 선택은 저장된 그날을 month date 선택으로 바꾸며, week 선택은 하루 차이까지만 원래 today를 쓰고, 그보다 늦으면 selection 없이 고른 주의 window를 pinned window로 보낸다(Q-08).
- **예외**: 그 주가 배출하는 날 이미 끝났으면(`window_end_before_today`) 서버가 거부하고, 생성은 큐를 막지 않는 거부 상태가 되며 Todo는 생기지 않는다.
- **결정 (2026-11-22, Q-08)**: 늦게 배출된 This Week·Next Week Custom Todo는 사용자가 고른 주의 미리보기 window를 pinned window로 그대로 만든다. 그 window가 이미 과거면 SR-074(Q-01)로 거부한다.
- **코드 반영 (2026-11-22, 레인 decided-uncovered)**: week 부분은 코드가 결정과 같다.
  - iOS: `stabilizedCustomTodoPayload`(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift`)는 하루를 넘겨 배출된 This Week·Next Week 생성을 거부하지 않고, selection 없이 저장된 `windowStart`·`windowEnd`·`precision`과 배출하는 날의 today로 보낸다. 요청(`TodoLifecycleAPIRequests.resolveCustomTodoWindow`)은 selection이 없을 때 `windowStart`·`windowEnd`·`precision`을 싣는다.
  - 서버: `planCustomTodoResolution`(`functions/src/custom-todos.js`)은 selection 없이 window가 온 요청을 `assertPinnedWeek`로 검사한다. precision `week`, 7일 window, 시작 요일이 요청의 `firstWeekday`(Calendar 기준 1=일요일)와 같고, 시작이 today+7일 이후가 아니며(Next Week 칩이 고를 수 있는 주만, SR-033), today는 서버 날짜 ±2일이어야 하고(아니면 `invalid_pinned_window`·`invalid_today`), `window_end < today`이면 `window_end_before_today`로 거부한다. 통과하면 `resolveCustomWindow`의 selection 없는 분기(`functions/src/lifecycle-selection.js`, 바꾸지 않음)로 그 window를 그대로 쓴다. 두 거부 이유는 `invalid-argument`로 매핑되어(`functions/src/index-todos.js`) iOS가 재시도 없이 거부 상태로 두므로 큐를 막지 않는다.
  - 배포 순서: 새 앱이 옛 서버에 selection 없는 요청을 보내면 지금처럼 `invalid_selection`(재시도 없음)으로 거부된다. 순서 제약은 없다.
  - **남은 것(SR-074, Q-01 범위)**: 같은 함수가 today·tomorrow·날짜 선택을 저장된 그날로 다시 고정할 때 그날이 오늘 이전이면 iOS는 미리 거부하지 않는다. 서버는 이제 그 요청을 `window_end_before_today`로 거부한다(SR-074 서버 resolver).
  - **에뮬레이터 확인**: `parentodo-ios/ParentodoTests/Integration/CustomTodoDrainQueueProgressionTests.swift` › unresolvableWeekCreateDoesNotBlockTheQueue는 거부되고 다음 operation이 배출된다. 그 테스트의 week(2026-07-06, 월요일 시작)는 `firstWeekday` 1(일요일)과 맞지 않아 `invalid_pinned_window`로 거부된다(에뮬레이터 로그). `window_end_before_today` 경로는 endedPickedWeekIsRejectedAsPast(2026-07-05 일요일 시작)가 본다.
  - **거부 문구 (2026-11-23, 리뷰 N-4)**: `window_end_before_today`는 `invalid-argument`로 와도 iOS가 `scheduleInPast`로 분류한다(`TodoLifecycleAPIErrorMapping.swift`). 그 operation은 `schedule_in_past`로 거부되고, Custom Todo 생성의 거부 문구는 "옮기지 않았다"가 아니라 "일정이 이미 지나서 할 일을 추가하지 않았다"(`store.custom_todo.error.schedule_in_past`, `FamilyDataStore.terminalOperationKey`)다.
- **출처**: `~/fuzzy-date-thermo-review-2026-11-15.md` F4, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift:136`(`stabilizedCustomTodoPayload`), `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryOperationTransactions.swift:163`.
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/lifecycle-selection.test.js` › "invalid today is rejected". `functions/test/custom-todos.test.js` › "a late-drained week create keeps the picked week as a pinned window", "a pinned week that has already ended is refused", "a pinned window must be one week with a current today".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/CustomTodoWeekDrainTests.swift` › weekDrainAfterMidnightKeepsPickedDay, weekDrainTwoDaysLateIsRejected(이름은 결정 전 동작이다. 본문은 이제 pinned 주로 보내는지 본다. 이름을 바꾸지 않는 규칙 때문에 그대로 두었다). `parentodo-ios/ParentodoTests/CustomTodoPinnedWeekRequestTests.swift` › pinnedWeekRequestSendsTheWindow. `parentodo-ios/ParentodoTests/Integration/CustomTodoDrainQueueProgressionTests.swift` › unresolvableWeekCreateDoesNotBlockTheQueue, endedPickedWeekIsRejectedAsPast. `parentodo-ios/ParentodoTests/ScheduleInPastRejectionTests.swift` › createRefusedAsPastIsNotInvalidRequest, rejectedCreateHasItsOwnWording.
- **trace replay**: out of scope.

### SR-074 Custom Todo 생성·편집은 오늘 이전에 끝나는 window를 거부한다 (결정, Rules 미반영)

- **규칙**: Custom Todo를 만들거나 window를 바꾸는 편집은 `window_end`가 오늘 이후여야 하며(오늘 끝나는 window는 허용), 클라이언트 폼, 서버 resolver, Rules가 모두 검사한다.
- **예외**: 완료 기록용 과거 Custom Todo는 만들지 않는다(결정에서 기각). 제목·메모만 바꾸는 편집은 window를 쓰지 않으므로 검사하지 않는다.
- **결정 (2026-11-22, Q-01, issue #97)**: 이동과 같은 "과거 일정 금지"를 Custom Todo 생성·편집에 적용한다.
- **코드 반영 상태**:
  - 클라이언트 폼: 코드 반영(2026-11-25, 레인 fix/q01-client). 규칙은 한 곳(`DateSelection.endsBeforeToday`, `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift`)에 있고 생성·편집 저장, 편집 저장소, 월 칩(SR-032)이 함께 쓴다. `NewEditViewModel.pastWindowError`(`NewEditViewModel+Saving.swift`)는 끝이 오늘 이전인 새 window를 저장하지 않는다. 생성은 `store.custom_todo.error.schedule_in_past`("추가하지 않았다"), 편집은 `todo.lifecycle_api.error.schedule_in_past`("옮기지 않았다") 문구다. 폼이 검사한 today(`NewEditViewModel.todayCivil`)를 생성 요청의 `today`로 그대로 보내므로 폼과 서버 resolver가 같은 날짜로 판정한다.
  - Siri 생성(`CaptureFuzzyTodoIntent`, `CaptureExactTodoToolIntent`)은 폼을 거치지 않아 클라이언트 검사가 없다. 지난 window는 서버 resolver가 배출 때 거부한다.
  - 서버 resolver: 코드 반영(2026-11-24, 레인 fix/q01-past-window). `planCustomTodoResolution`(`functions/src/custom-todos.js:68`)은 selection·pinned 주 어느 쪽이든 계산한 window의 끝이 요청 `today`(두 분기가 이미 서버 UTC 날짜 ±2일로 확인한 값)보다 앞이면 `window_end_before_today`로 거부한다(`functions/src/custom-todos.js:85`). 이 오류는 이미 `invalid-argument`로 매핑되어 있다(`functions/src/index-todos.js:111`). `resolveCustomWindow`(`functions/src/lifecycle-selection.js`)는 바꾸지 않았다.
  - Rules: `validCustomTodoScheduleFields`(`parentodo-ios/firestore.rules:646`)는 `start <= end`만 본다. 생성과 window를 바꾸는 수정에서 끝이 오늘 이전이면 거부해야 한다. Rules에는 `request.time`뿐이므로 기기 today를 막지 않도록 가장 이른 civil date(UTC−12) 기준으로 비교한다.
  - 편집: SR-072. 배출: SR-073.
- **출처**: 소유자 결정 2026-11-22(Q-01), GitHub issue #97, 위 코드 경로.
- **TLA 모델**: no(Custom Todo, today 없음).
- **Node 테스트**: yes(서버 resolver만). `functions/test/custom-todos.test.js` › "a selected window that ends before today is refused", "the past check uses the client's today, not the server date", "a pinned week that has already ended is refused".
- **Swift 테스트**: yes(클라이언트). `parentodo-ios/ParentodoTests/NewEditPastWindowTests.swift` › createRefusesAMonthPortionThatEndedBeforeToday, createRefusesAPastDayOfThisMonth, createKeepsAWindowThatEndsToday, createSendsTheSameTodayTheFormChecked. `parentodo-ios/ParentodoTests/DateSelectionTests.swift` › aWindowEndingTodayIsKeptAndOneEndingYesterdayIsRefused. 편집은 SR-072.
- **trace replay**: out of scope. 계약에 생성·편집 동작이 없다.

### SR-075 Custom Todo의 월·연 이동은 시작일을 월 규칙으로 옮기고 window 길이(일수)를 지킨다 (결정)

- **규칙**: Custom Todo에 월·연 offset을 주면 시작일은 월 덧셈 규칙(SR-014, 말일에서 잘림)으로 옮기고, 끝은 새 시작일에 원래 window의 일수(끝 − 시작)를 더한 날로 정한다. 단, 원래 window가 한 달 전체(1일~그 달 말일)이고 새 시작일이 1일이면 새 window는 새 시작일이 든 달 전체다(2월 1–28일 + 1개월 = 3월 1–31일). offset 형태(월·연, 일·주, 스테퍼·날짜 선택·연 이동)와 관계없이 같다(OD-2). 그래서 iOS가 보내는 일 offset(`{day: 28}`)도 한 달 전체를 지킨다. 두 달 이상 window나 새 시작일이 1일이 아닌 이동은 일수를 지킨다(G22b, G22e).
- **예외**: 한 달 전체 예외 밖에서는 일·주 offset이 시작과 끝을 같은 일수만큼 옮기므로 두 방식의 결과가 같다. Guide Todo는 이 규칙이 아니라 SR-042·SR-043을 따른다.
- **예시** (기대 값):
  - G18: 2027-01-29..01-31, 스테퍼 +1개월 → 02-28..03-02(한 달 전체가 아님, 일수 2 유지).
  - G19: 2027-02-01..02-28, 스테퍼 +1개월(요청 `{day: 28}`) → 03-01..03-31.
  - G20: 2028-03-01..03-31, 스테퍼 −1개월(요청 `{day: −29}`) → 2028-02-01..02-29.
  - G21: 2028-02-01..02-29, 스테퍼 +12개월(요청 `{day: 366}`, +1년과 같다) → 2029-02-01..02-28.
  - G22: 2027-02-21..02-28, 스테퍼 +1개월 → 03-21..03-28.
  - G22a: 2027-02-01..02-28, 날짜 선택 2027-05-01(요청 `{day: 89}`) → 05-01..05-31.
  - G22b: 2027-02-01..02-28, 스테퍼 +1개월 +1일 → 03-02..03-29(새 시작일이 1일이 아님).
  - G22c: 2027-02-01..02-27(한 달 전체가 아님), 스테퍼 +1개월 → 03-01..03-27.
  - G22d: 2027-01-01..01-31, 날짜 선택 2027-02-15 → 02-15..03-17.
  - G22e: 2027-01-01..02-28(두 달), 스테퍼 +1개월 → 02-01..03-31(일수 58 유지).
- **결정 (2026-11-22, Q-10)**: iOS 방식으로 정한다. 서버를 고친다. 같은 날 추가 결정(Q-10 예외, OD-2): 한 달 전체 window를 새 시작일이 1일인 곳으로 옮기면 한 달 전체를 유지하고, wire 형식은 바꾸지 않는다. 서버 코드는 결정과 같다(fix/server-custom-month): `planChainShiftCommit`(`functions/src/lifecycle-shift.js`, `isCustomTodo`·`isWholeCalendarMonth`)은 범위가 한 줄이고 `guide_id`·`subscription_id`가 없는 Todo(SR-067 조건)의 끝을 `currentEnd + (start − currentStart)일`로 정하고, 원래 window가 한 달 전체이고 새 시작일이 1일이면 새 시작일이 든 달의 말일로 정한다. Guide Todo는 그대로 `shiftInclusiveEnd`(SR-042)를 쓴다.
- **코드**: iOS도 결정과 같다(2026-11-24, `fix/ios-shift-rules`). `ScheduleShiftService.customWindowEnd`(`parentodo-ios/Parentodo/Sources/Models/CustomTodoWindowShift.swift`)가 서버와 같은 끝을 정하고, 시트의 Custom 이동(`shiftCustomTodo`), Custom 시작 Todo의 연쇄 요청(`shiftWithChain`), 시트의 과거 일정 검사(`FamilyDataStore.customShiftEndsOnOrAfterToday`와 `ScheduleShiftService.customFeasibility`, Apply의 planner 검사)가 모두 이 끝을 쓴다. 그래서 iOS 낙관적 값과 서버 값이 같다(예: 2월 1–28일 + 1개월 = 3월 1–31일). 서버 golden G18–G22e와 OD-2 19개 행을 Swift에서 그대로 고정한다(`parentodo-ios/ParentodoTests/CustomTodoWholeMonthShiftTests.swift`).
- **영향**: iOS 앱은 Custom Todo 이동을 일수로 보낸다(`applyCustomShift`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleShift.swift:127`). 그래서 사용자 앱에서는 차이가 생기지 않고, 월·연 offset을 직접 보낸 callable 호출과 두 planner의 비교에서만 차이가 난다.
- **관련 기록**: `docs/research/schedule/shift-bugs-vs-formal-2026-11-22.md`(origin/fix/functions-deps-callers) :6은 `{year:1}` 이동에서 iOS와 서버가 다른 22개 경우를 적지만 세부가 없다. origin/formal/swift-replay의 parity vector 2000개 중 연 offset은 416개(Guide 340, Custom 76)이고, 알려진 차이 목록에 든 연 offset은 Custom `v0496` 하나(이 규칙)다. vector에는 anchor가 없어서 anchor 재계산 경로의 연 이동은 확인하지 못했다.
- **출처**: 소유자 결정 2026-11-22, origin/formal/swift-replay의 `ShiftParityVectorTests+KnownDifferences.swift` `custom-month-end` 분류.
- **TLA 모델**: no(Custom Todo, 월 산술 없음).
- **Node 테스트**: yes. `functions/test/lifecycle.test.js` › "soloRelative month shift of a custom Todo moves the start by the month rule and keeps the length in days", "soloPinned month shift of a custom Todo moves the start by the month rule and keeps the length in days", "a whole-month custom Todo shifted back by a month into February stays a whole month", "a whole-month custom Todo shifted by a year stays a whole month", "a custom Todo window that is not a whole month keeps its length in days on a month shift", "a whole-month custom Todo shifted by a month and a day keeps its length in days", "a month shift of a guide Todo still applies the month rule to the end", 달력 oracle golden G18–G22e와 OD-2 행("G19 wire: custom 2027-02-01..2027-02-28 + {"day":28} -> 2027-03-01..2027-03-31" 등, wire 형식 포함), "G22b as two moves: +1 month keeps the whole month, then +1 day keeps its day count", "a guide Todo with a whole-month window moved to a 1st by days keeps the guide end rule, not the whole-month rule". `functions/test/window-inclusive-end.test.js` › "a month shift of a stored whole-month window keeps the month's last day". `functions/test/shift-parity-vectors.test.js` › "ShiftParity/vectors.json is what the server shift code gives now"(다시 만든 vector에서 `custom-month-end` 9개 vector(v0086, v0279, v0496, v0499, v0683, v1020, v1211, v1303, v1722)만 바뀌었고, 모두 iOS 값인 원래 일수를 지킨다).
- **Swift 테스트**: yes(parity). `parentodo-ios/ParentodoTests/ShiftParityVectorTests.swift`: 9개 vector가 이제 iOS와 같다. `ShiftParityVectorTests+KnownDifferences.swift`에서 `custom-month-end` 분류와 9개 항목을 지웠다(그 suite는 같아진 vector를 실패로 본다). 한 달 전체 예외는 vector에 없어서 iOS 차이는 여기서 드러나지 않는다.
- **trace replay**: planned(parity vector).

## I. today와 과거 일정 금지

### SR-080 사용자 이동 뒤 어떤 window도 오늘보다 먼저 끝나지 않는다

- **규칙**: 사용자 이동이 쓰는 모든 줄(시작 Todo와 연쇄 뒤 Todo 전부)의 `window_end`가 오늘 이후여야 하며, 오늘 끝나는 window는 허용하고, 하나라도 어기면 이동 전체를 거부한다.
- **예외**:
  - iOS는 시트의 ViewModel에서 검사한다. `ScheduleShiftService`는 `today` 인자를 받지만 쓰지 않는다. Swift replay가 서비스만 구동하면 거부가 나오지 않는다(D-3).
  - 서버는 결정(Q-03, 2026-11-25 시간대 규칙)으로 요청을 평가하는 순간의 서버 시각을 요청이 실은 기기 시간대의 날짜로 바꿔 쓴다(SR-006, 서버 반영 2026-11-25). `time_zone`을 싣지 않는 요청(지금의 iOS 앱)은 UTC−12 기준이라 iOS보다 최대 하루 이상 느슨하다. iOS가 `time_zone`을 보내는 것은 아직이다(SR-006).
  - anchor 재계산, Guide 업그레이드에는 이 규칙이 없다. Custom Todo 생성·편집은 결정(Q-01)으로 같은 규칙을 따른다(SR-074, 코드 미반영).
- **세부**: iOS 검사는 쓰기가 만들 window를 본다. Store의 이동 계획은 `store.scheduleAnchorDates(for:)`를 서비스에 넘겨 anchor 재계산 window로 판정하므로, 단계 산술 window(2월 말 + 1개월: 끝 03-28)와 실제로 쓰는 window(03-31)가 다를 때도 검사와 쓰기가 같은 window를 쓴다.
- **결정 (2026-11-22, Q-02)**: 결과(또는 연쇄 뒤 Todo 하나라도)가 여전히 과거인 이동은 지금처럼 거부한다. 코드는 이미 결정과 같다.
- **출처**: 소유자 규칙 "no past schedules"(레인 브리프), GitHub issue #97, `functions/src/lifecycle-shift.js:293`(`window_end_before_today`), `functions/src/chain-shift.js:211`, `docs/plans/testing/2026-11-14-shiftfix-guard-review.md`(:14-23), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:31`(`canApply`), `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:45`(`shiftedRows`), `FamilyDataStore.moveFeasibility`와 `ScheduleShiftService.moveFeasibility`, Custom Todo는 `FamilyDataStore.customMoveFeasibility`와 `ScheduleShiftService.customFeasibility`.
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

- **규칙**: 서버는 `window_end_before_today`·`target_not_pending`·`target_not_in_scope`를 `failed-precondition`으로, 매핑 목록에 없는 `guide_anchor_conflict`는 `internal`로 돌려주고, iOS는 `window_end_before_today`를 "과거 일정이라 옮기지 않았다"(`.scheduleInPast`, 재시도 없음)로, 그 밖의 `FAILED_PRECONDITION`을 `.stale`(다른 기기의 수정)로 분류한다(2026-11-22 Q-09 반영 전에는 모두 `.stale`이었다).
- **예외**: 시트 경로에서는 iOS가 과거 일정과 conflict 구독을 먼저 걸러 서버까지 가지 않는다. 큐에 있다 늦게 배출된 이동은 서버에서 거부되고 `schedule_in_past`로 끝난다.
- **결정 (2026-11-22, Q-09)**: `window_end_before_today` 거부는 "다른 기기의 수정"이 아니라 "과거 일정이라 옮기지 않았다"로 알린다.
- **코드 반영 (2026-11-22, 레인 decided-uncovered)**: `TodoLifecycleErrorClassifier.classify`(`parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift`)가 `FAILED_PRECONDITION` + `window_end_before_today`를 `isStale`보다 먼저 `.scheduleInPast`로 분류한다. 다른 `FAILED_PRECONDITION`은 그대로 `.stale`이다. 큐는 이것을 재시도 없는 `schedule_in_past`(`TodoMutationErrorCode.scheduleInPast`)로 거부하고(`TodoMutationOperationFailure.operationErrorCode`), 알림은 `FamilyDataStore.terminalOperationMessage`가 `ErrorText.lifecycleScheduleInPast`("The Todo was not moved because its new dates are already in the past.", Todos 표 en·ja·ko)를 쓴다. Rules의 거부 코드 목록(`parentodo-ios/firestore.rules` `validOperationRejection`)에 `schedule_in_past`를 더했다.
  - **배포 순서 (정확한 순서, SR-073·SR-029 Guide 업그레이드와 하나로 합친 순서)**: 1) Firestore Rules를 모든 데이터베이스(dev, prod)에 배포한다. 2) Cloud Functions를 배포한다(SR-073의 `assertPinnedWeek`, SR-029의 Guide 업그레이드 `today`). 3) 그 다음에 앱을 배포한다. 이유: 새 앱이 옛 Rules에 `schedule_in_past` 거부를 쓰면 Rules가 그 쓰기를 막는다. `persistDrainFailure`가 false를 돌려 그 operation은 queued로 남아 계속 재시도된다. 큐는 오래된 operation부터 차례로 배출하므로, 그 기기에서 그 사용자의 뒤 operation이 모두 막힌다(완료·이동·생성 모두). Functions를 앱보다 먼저 두는 이유: 새 앱의 pinned week 요청을 옛 서버가 받으면 `invalid_selection`(재시도 없음)으로 거부되어 Todo가 생기지 않는다. 큐는 막히지 않는다. Guide 추가의 배출 시점 필터(SR-029)는 지금 Rules가 이미 허용하므로 순서 제약이 없다. Guide 업그레이드의 `today`(SR-029)도 이 순서를 바꾸지 않는다. 새 서버는 `today`가 없는 이전 앱의 요청을 UTC−12 날로 받으므로(전환 규칙, 소유자 결정 2026-11-25) Functions 배포가 앱 업데이트에 기대지 않는다.
  - **정적 검사**: 배포 순서를 저장소 안에서 검사하는 싼 방법은 없다(배포된 Rules 상태가 저장소 밖에 있다). Swift enum과 Rules 거부 코드 목록이 같은지는 `TodoMutationRulesContractTests` › terminalCodesMatchRulesRejectionList가 본다. 배포 전 배포된 Rules에 `schedule_in_past`가 있는지 보는 release-verify 단계는 후속 작업으로 남긴다.
  - **옛 앱**: 옛 앱은 모르는 `last_error_code`를 가진 operation 문서를 읽지 못해 목록에서 뺀다(`TodoMutationOperationCodec.errorCode(from:)`가 nil, `operations(from:)`가 `compactMap`). 거부된 operation이므로 배출·투영에는 영향이 없고, 그 기기에서 알림만 뜨지 않는다.
  - **Rules 에뮬레이터 확인 (3차)**: `scripts/verify/rules-test-operation-drains.js`가 `schedule_in_past` 거부 쓰기는 허용되고 목록에 없는 코드(`window_end_before_today`)는 거부되는 것을 확인한다. Rules에서 `schedule_in_past`를 빼면 이 케이스가 403으로 실패하는 것도 확인했다.
  - `guide_anchor_conflict`가 `internal`로 가는 문제(발견 B-3)는 이 결정과 별개로 남는다.
- **출처**: `functions/src/index-todos.js:84`, `functions/src/index-shared.js:15`(`callableError`), `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift:73`(`isStale`).
- **TLA 모델**: no.
- **Node 테스트**: no.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleInPastRejectionTests.swift` › windowEndBeforeTodayIsNotStale, otherFailedPreconditionsStayStale, pastScheduleRejectsWithoutRetry, rejectedShiftHasItsOwnWording. `parentodo-ios/ParentodoTests/TodoMutationRulesContractTests.swift` › terminalCodesMatchRulesRejectionList.
- **trace replay**: planned. replay 어댑터의 오류 코드 표가 이 매핑을 쓰지 않도록 planner의 `Error.message`를 직접 읽는다.

## J. 완료, 되돌리기, `occurred_on`

### SR-090 완료는 상태와 기록만 바꾼다

- **규칙**: 완료는 pending → done으로 바꾸고 `completed_at`(서버 시각), `completed_by`(행위자), 선택 입력 `occurred_on`(civil date, 화면 기본값은 오늘)만 쓰며 window·intent·`sort_order`는 바꾸지 않는다.
- **예외**: 완료·되돌리기는 서버 함수 없이 클라이언트 Firestore 쓰기와 Rules로 처리한다.
- **결정 (2026-11-22, Q-06)**: `occurred_on`은 미래일 수 없다(오늘까지). 과거 날짜는 window보다 한참 이전이어도 허용한다.
- **코드**: iOS는 결정과 같다(2026-11-24, `fix/ios-shift-rules`). 화면은 오늘까지만 고르게 하고(`parentodo-ios/Parentodo/Sources/Views/Main/TodoCompletionDateSheet.swift`, `in: ...store.completionDateCeiling()`), `FamilyDataStore.toggleTodo`는 기기 civil today(`clock`)보다 뒤인 `occurred_on`을 쓰기 전에 거부한다(`TodoUpdateMutationValidator.validateOccurredOn`, 문구 `todo.error.occurred_on_in_future`). Swift 테스트: `parentodo-ios/ParentodoTests/TodoCompleteFutureOccurrenceTests.swift`.
- **코드 미반영**: Rules는 형식만 본다(`validOptionalCivilDate`, `parentodo-ios/firestore.rules:535` 완료 전이, `:270`·`:312` 문서 형식). 완료 전이에서 `occurred_on`이 오늘 이후면 거부해야 한다. Rules에는 `request.time`뿐이므로 기기 today를 막지 않도록 가장 늦은 civil date(UTC+14) 기준으로 비교한다.
- **출처**: `docs/data-model-decisions.md` §2.3 "occurred_on (기록 전용 필드)", `parentodo-ios/firestore.rules:521`(`validClientStatusTransition`), `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryClientLifecycle.swift:260`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:125`.
- **TLA 모델**: yes(`OccurrenceWriteKeepsSchedule`). 상태 조건(pending에서만)도 담는다.
- **Node 테스트**: n/a(서버 함수 없음). Rules 테스트는 에뮬레이터 스위트 몫이다.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoLifecycleClientMutationTests.swift` › transitionMatchesServerFields. `parentodo-ios/ParentodoTests/FamilyDataStoreTodoMutationTests.swift` › toggleTodoOptimistic.
- **trace replay**: planned. Node 어댑터에는 구동할 실제 함수가 없다. `UNSUPPORTED Complete`를 허용 목록에 이유와 함께 넣거나, Rules 에뮬레이터로 구동해야 한다.

### SR-091 되돌리기는 완료 기록 세 가지를 함께 지운다

- **규칙**: done → pending은 `completed_at`·`completed_by`·`occurred_on`을 모두 `null`로 지우고, window·intent·`sort_order`는 그대로 둔다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 "Done → Pending revert 처리 (M8 보강)", `parentodo-ios/firestore.rules:521`, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryClientLifecycle.swift:260`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift:135`.
- **TLA 모델**: yes(`PendingHasNoOccurrence`, `OccurrenceWriteKeepsSchedule`).
- **Node 테스트**: n/a.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoLifecycleClientMutationTests.swift` › transitionMatchesServerFields. `parentodo-ios/ParentodoTests/FamilyDataStoreTodoMutationTests.swift` › toggleTodoOptimistic.
- **trace replay**: planned(SR-090과 같은 Node 제약).

### SR-092 pending인데 `occurred_on`이 남은 문서는 읽을 때 무시한다

- **규칙**: LWW 병합으로 `status != done && occurred_on != nil`이 생기면 쓰기를 거부하지 않고, 읽을 때 `occurred_on`을 무시한다.
- **예외**: 없음.
- **출처**: `docs/data-model-decisions.md` §2.3 "병합 경로 주의", `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift:85`.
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
- **출처**: `docs/data-model-decisions.md` §2.3 "pair 술어 (3-state)", `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-user-scenarios.md`(보관, :9), `docs/archive/superseded/2026-11-22/policies/domain/data-model-round5-review-summary.md`(보관, :9), `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift:22`, `parentodo-ios/Parentodo/Sources/Models/IntervalStatus.swift:44`(조건 없음은 `satisfied`).
- **TLA 모델**: wrong. `EffectiveDate`에 done인데 `occurredOn`이 없을 때의 `window_start` 대체가 없고(모델의 Complete는 늘 날짜를 준다), skipped·archived가 없다.
- **Node 테스트**: n/a(서버는 간격을 계산하지 않는다).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleIntervalValidatorTests.swift` › test_returnsSatisfiedWhenIntervalDoesNotApply, test_returnsUnknownWithoutPredecessor, test_returnsViolatedUsingDoneOccurrenceDate, test_usesIDToOrderEqualSortOrders, test_excludesCustomSkippedAndArchivedTodos.
- **trace replay**: out of scope(파생 읽기 값).

### SR-095 skipped와 archived는 이동하지 않고, pending 복원은 window를 현재 anchor로 다시 계산한다

- **규칙**: skipped·archived Todo는 이동 후보가 아니고(SR-060), 보관은 상태와 보존 필드만 바꾸며 window는 그대로 둔다. pending으로 복원하는 규칙 기반 비pinned Guide Todo는 `window_start`·`window_end`를 현재 anchor + 규칙 + 저장 offset으로 다시 쓴다(Q-07).
- **예외**:
  - done·skipped로 복원하면 window를 그대로 둔다.
  - pinned Todo와 Custom Todo는 window를 그대로 둔다.
  - anchor를 모르면(`birth_civil_date` 없음, subscription anchor 없음, `anchor_backfill: conflict`) 저장 window를 그대로 두고 복원은 성공한다.
  - 다시 계산한 window의 끝이 오늘보다 이전이어도 거부하지 않고 그대로 쓴다(지연으로 보인다, SR-015).
  - solo relative 이동이 pin을 버린 Guide Todo는 `relativeOffset`이므로 anchor + 그 offset으로 다시 계산한다.
  - 출생·예정일 anchor는 Member `birth_civil_date`만 쓴다. subscription `anchor`에 남은 옛 출생일 값은 쓰지 않는다(`guideAnchorCivilDate`, SR-024와 같은 anchor).
- **결정 (2026-11-22, Q-07)**: 복원은 현재 anchor로 baseline을 다시 계산한다. pinned Todo는 빼고, 사용자 이동 delta(`relativeOffset`)는 유지한다(§2.2 규칙, SR-023·SR-024와 같은 계산). 원본 결정 로그 §2.2 M3와 같다(C-03 해소).
- **코드 반영**: 저장되는 복원 쓰기는 모두 위 규칙을 따른다.
  - 서버: `restoredGuideWindow`(`functions/src/restore-window.js:25`)가 `guideAnchorCivilDate` + `resolveWindow`로 계산하고, `restoredWindowFields`(`functions/src/restore-window.js:35`)가 같은 transaction에서 anchor 주인 Member와 subscription을 읽는다. `restoreTodo`(`functions/src/todo-lifecycle.js:104`), `restoreMember` 연쇄 복원(`functions/src/members.js:183`), `cascadeMemberArchive` 복원 분기(`functions/src/member-cascade.js:121`)가 이것을 쓴다.
  - iOS: 복원 client transaction이 Member와 subscription을 읽고(`parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryClientLifecycle.swift:120`), `TodoRestoreWindow.fields`(`parentodo-ios/Parentodo/Sources/Repositories/TodoRestoreWindow.swift:25`)가 `ScheduleShiftReplay.restoredWindow`(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:83`)로 서버와 같은 window를 만든다. 이 함수는 `ScheduleShiftReplay.window`(`parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift:39`)를 부른다. `undoDeleteTodo`도 같은 `.restore` 경로라서 같이 다시 계산한다.
  - iOS 화면(낙관적 로컬 전이): `TodoLifecycleTransitionFactory.restore`·`undoDelete`(`parentodo-ios/Parentodo/Sources/Models/TodoStatusTransitionServiceTransitionFactory.swift:51`, `:128`)도 같은 `restoredWindow`로 window를 바로 바꾼다. 그래서 복원을 누르면 서버 응답 전에(오프라인이어도) 새 window가 보인다. anchor는 store가 Member와 Guide subscription 모델에서 `GuideAnchorResolution.restoreAnchor`(`parentodo-ios/Parentodo/Sources/Models/GuideAnchor.swift:99`)로 찾는다(`restoreAnchorDates`, `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleAnchor.swift:9`). Member 복원의 로컬 미러(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreLifecycleGuideMember.swift:94`)도 같다.
  - Rules: `restoredWindowRecompute`(`parentodo-ios/firestore.rules:489`)는 pending 복원, `schedule_rule`·`anchor_ref`가 있고 pinned가 아닌 Todo, 엄격한 civil date, 시작 ≤ 끝일 때만 복원 쓰기의 window 변경을 받는다(`validClientRestoreUpdate`, `parentodo-ios/firestore.rules:499`). window 필드가 없는 예전 복원 쓰기도 그대로 받는다.
- **출처**: `docs/data-model-decisions.md` §2.2 "Acceptance (M3)", `functions/src/restore-window.js:25`, `parentodo-ios/Parentodo/Sources/Repositories/TodoRestoreWindow.swift:25`, `parentodo-ios/firestore.rules:489`.
- **TLA 모델**: no(두 상태가 없다).
- **Node 테스트**: yes. `functions/test/restore-window.test.js`(공유 fixture `functions/test/fixtures/restore-window.json` 14행) › "restore window: a pending Guide Todo is recomputed from the changed birth date" 외, "restore window equals the anchor recalculation of a pending twin: …"(같은 anchor 변경에서 SR-024 `planMemberAnchorRecalculation`과 같은 window). `functions/test/dmv2-emulator.integration.test.js` › "Q-07 restoreTodo and the restoreMember cascade recompute a pending Guide Todo from the current birth date".
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/TodoRestoreWindowTests.swift` › restorePayloadMatchesServer(같은 fixture), anchorDocumentsAreReadOnlyWhenNeeded. `parentodo-ios/ParentodoTests/Integration/TodoRepositoryLifecycleClientTransactionTests.swift` › restoreRecomputesGuideWindowThroughRules. `parentodo-ios/ParentodoTests/TodoStatusTransitionServiceTests.swift` › restoreRecoversPreviousStatus. `parentodo-ios/ParentodoTests/TodoOptimisticRestoreWindowTests.swift` › restoreTransitionMatchesServer, undoDeleteTransitionMatchesServer(같은 fixture), storeRestoreShowsRecomputedWindowAtOnce, memberRestoreMirrorsRecomputedWindow.
- **Rules 테스트**: yes. `scripts/verify/rules-test-restore-window.js`.
- **trace replay**: out of scope. 계약 상태에 skipped·archived가 없다.

### SR-096 표시용 window 계산은 실패하지 않는다

- **규칙**: `ScheduleResolver.resolveWindow`는 규칙과 anchor가 있으면 다시 계산하고 intent를 적용하며, 없으면 캐시 window와 진단을, 캐시도 깨졌으면 `1970-01-01`과 `malformedCachedWindow`를 돌려준다.
- **예외**: production 호출자는 없다(테스트만 쓴다). 표시는 저장 window를 쓴다.
- **출처**: `docs/data-model-decisions.md` §2.1 "Resolve 로직", `docs/architecture/ScheduleShiftService.md`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:60`.
- **낡은 서술**: S-16. `docs/archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary.md`(보관, :113)는 `resolveWindow`가 끝에 offset을 그대로 더한다고 적었다. 지금 relativeOffset 경로는 포함 끝 규칙(`applyingAsSingleTodoOffset(toWindowEnd:)`, `parentodo-ios/Parentodo/Sources/Models/ScheduleResolver.swift:111`, SR-042)을 쓴다(코드 읽기로 확인, 실행하지 않음).
- **TLA 모델**: no.
- **Node 테스트**: n/a.
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/ScheduleResolverDateTests.swift` › missingAnchorUsesCachedWindow, malformedCachedWindowUsesSafeFallback.
- **trace replay**: out of scope.

### SR-097 되돌리기로 최소 간격 위반이 생기면 먼저 확인 dialog를 띄운다 (결정)

- **규칙**: done → pending 되돌리기 뒤 그 Todo의 최소 간격 상태가 `violated`이면 쓰기 전에 확인 dialog를 띄우고, 사용자가 확인하면 되돌린 뒤 위반을 행 배지(SR-094)로 보인다. 위반은 쓰기를 거부하지 않는다(SR-047).
- **예외**: 위반이 아니면(`satisfied`·`unknown`) dialog 없이 되돌린다. `docs/data-model-implementation-gap-report.md` MI-03은 이 확인 상태를 범위 밖으로 남겼다.
- **결정 (2026-11-22, Q-12)**: `docs/data-model-decisions.md` §2.3 "Done → Pending revert 처리 (M8 보강)"(:543)대로 확인 dialog를 더한다.
- **코드 반영 (2026-11-22, 레인 decided-uncovered)**: 코드가 결정과 같다. Home의 두 되돌리기 경로(완료 행 다시 누르기 `HomeView.completeTodo`, 완료 토스트의 되돌리기 `undoCompletedTodo`)가 `HomeView.revertCompletedTodo`를 거친다. 이 함수는 `FamilyDataStore.revertIntervalPrompt(for:)`(`parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift`, 되돌린 사본에 `ScheduleIntervalEvaluator.violation`)가 위반을 찾으면 `HomeDialog.revertIntervalViolation`(`parentodo-ios/Parentodo/Sources/Views/Main/HomeView+Alerts.swift`, 취소·되돌리기)을 띄우고, 아니면 바로 되돌린다. 확인하면 그때도 done이면 `toggleTodo`로 되돌린다. `FamilyDataStore+TodoToggle.swift`(형식 모델 coverage 파일)는 바꾸지 않았다. 다른 done → pending 경로는 Sources에 없다(`toggleTodo(`·`toggleTodoStatus(` 호출자 검색: 일괄 완료 `completeSelectedTodos`, 알림 완료, 완료 날짜 시트는 pending만 다룬다). dialog 문구는 결정 로그(:543)대로 두 Todo 이름과 간격을 넣는다(3차 수정). `FamilyDataStore.revertIntervalPrompt(for:)`가 `ScheduleIntervalEvaluator.violation`의 앞 Todo와 최소 간격을 `RevertIntervalPrompt`에 담고, 간격은 `MinimumIntervalText`(`DateComponentsFormatter`, 주·일·월)로 읽기 쉽게 쓴다. ko 문구: "‘[B]’ 할 일은 ‘[A]’ 할 일보다 N 이상 뒤에 있어야 해서, 되돌리면 간격 위반이에요. 계속할까요? ‘[B]’ 할 일에 ‘간격 부족’ 배지가 붙어요."(A는 앞 Todo, B는 되돌리는 Todo). en·ja도 같은 뜻이다. 결정 로그와 다른 점: 결정 로그의 "[A]가 [B]보다 뒤에 있어"는 순서가 뒤바뀐 경우만 말한다. 순서는 맞지만 너무 가까운 경우도 위반이므로, 두 경우 모두 참인 "N 이상 뒤에 있어야 해서"로 썼다. 표시는 SR-094 행 배지 `todo.interval.violated`("간격 부족"/"Interval conflict"/"間隔不足")라고 문구에 이름을 쓴다. 제목은 다른 Home dialog처럼 명사구 "완료 되돌리기"/"Undo Completion"/"完了の取り消し"다.
- **현재 코드**: 위와 같다. 위반이면 dialog, 확인 뒤 되돌리고 위반은 행 배지로 보인다.
- **출처**: 소유자 결정 2026-11-22(Q-12), `docs/data-model-decisions.md` :543, `parentodo-ios/Parentodo/Sources/Views/Main/HomeView.swift`(`revertCompletedTodo`), `parentodo-ios/Parentodo/Sources/Views/Main/HomeView+Alerts.swift`(`revertIntervalViolation`), `parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift`(`intervalViolationAfterRevert`, `revertIntervalPrompt`).
- **TLA 모델**: no.
- **Node 테스트**: n/a(서버 함수 없음).
- **Swift 테스트**: yes. `parentodo-ios/ParentodoTests/RevertIntervalConfirmationTests.swift` › revertIntoViolationIsViolated, revertKeepingIntervalIsSatisfied, revertDialogLayout, revertDialogNamesBothTodosAndInterval, minimumIntervalText. View 연결(행·토스트에서 dialog가 뜨는 것)은 UI 테스트가 없다(빌드로만 확인).
- **trace replay**: out of scope.

## K. 동시성과 오프라인 큐

### SR-100 이동은 내구 큐로 직렬화하고, 성공 뒤 재시도는 stale로 끝난다

- **규칙**: 이동은 `family/{familyId}/operations`의 `scheduleShift` 작업으로 큐에 들어가고, 서버는 같은 ID의 등록 내용과 요청을 비교하며(`operation_request_mismatch`), 이미 성공한 요청을 다시 보내면 `stale_updated_at`으로 거부되어 클라이언트가 terminal stale로 큐에서 지운다.
- **예외**: 등록 없는 callable 직접 호출(pinned 포함)도 받는다. 결정(Q-05)으로 `mode: "chain"`의 pinned 요청은 `invalid_chain_intent`로 거부한다(SR-065). 단독 pinned 직접 호출은 계속 받는다.
- **출처**: `functions/src/chain-shift.js:91`(`assertChainShiftRegistration`), `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIErrorMapping.swift:66`.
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
- **예외**: 없음. 클라이언트는 배출 전에 다시 검사하지 않는다.
- **결정 (2026-11-22, Q-09)**: 배출 때 결과가 과거면 지금처럼 거부한다(오늘로 맞추거나 서버 검사를 건너뛰지 않는다). iOS는 이를 stale이 아니라 "과거 일정이라 옮기지 않았다"로 알린다. 배출 시점 today는 서버가 그 요청을 평가하는 순간에 기기 시간대로 구한 날이다(Q-03, 2026-11-25 시간대 규칙, SR-006).
- **코드 반영**: 알림 분류는 SR-083에서 반영했다(`schedule_in_past`, 재시도 없음). 서버는 평가하는 순간에 요청의 기기 시간대로 today를 구하고(SR-006), 시간대를 내구 등록 비교에 넣지 않는다(2026-11-25, `functions/src/chain-shift.js:148`). 그래서 늦게 배출된 이동은 서버가 평가하는 날로 검사된다. 보내는 중에 기기 자정이 지나거나 멈춘 앱이 몇 시간 뒤에 보내도 같다. iOS가 배출 때 `time_zone`을 싣는 것은 아직이다(SR-006).
- **출처**: `functions/src/chain-shift.js:148`, `functions/src/lifecycle-shift.js:293`, `docs/data-model-decisions.md` §3.2(오프라인 FIFO 큐).
- **TLA 모델**: no.
- **Node 테스트**: yes. `functions/test/shift-time-zone.test.js` › "Q-03 zone: time_zone is not part of the durable registration compare (a retry from another zone is the same request)", "Q-03 zone: a send delayed by hours across local midnight (built 23:50 on D, evaluated 05:00 on D+1) is judged on D+1".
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
- 판정: 더 늦고 구체적인 ADR 0002를 따른 코드가 계약과 맞다. §2.1의 약속은 anchor를 아는 Guide Todo에만 성립한다. 남는 제품 판단 Q-04는 "받아들인다"로 결정됐다(2026-11-22).

### C-03 복원 시 baseline 재계산

- 문서: `docs/data-model-decisions.md` §2.2 "Acceptance (M3)"는 archived → 복원할 때 현재 anchor로 baseline을 다시 계산한다고 한다.
- 코드: 2026-11-22 Q-07 전에는 서버 `restoreTodo`와 iOS 복원이 상태와 보존 필드만 되돌렸다. 지금은 pending 복원이 window를 다시 계산한다(SR-095).
- 판정: 원본 결정 로그이므로 기본은 코드가 이긴다. 다만 보관 중에 출생일이 바뀌면 복원된 Todo가 옛 anchor의 window를 가지므로 Q-07로 올렸다. 소유자는 §2.2처럼 다시 계산하기로 결정했다(2026-11-22). 저장되는 복원 쓰기와 낙관적 로컬 전이 모두 이제 결정과 같다(SR-095 코드 반영).

### C-04 today의 시간대

- 문서: `docs/data-model-decisions.md` §2.1 "(3) TimeZone"은 Phase 1에서 기기 시간대를 쓴다고 한다. §2.3 Acceptance도 `today = Date().civilDateString`이다.
- 코드: 서버 이동 검사는 요청을 평가하는 순간의 서버 시각을 요청이 실은 기기 시간대(`time_zone`)의 civil date로 바꿔 쓴다(SR-006, 2026-11-25). 시간대를 싣지 않은 요청만 UTC−12의 가장 이른 날짜를 쓴다.
- 판정: 서버가 기기 today를 알 수 없어서 생긴 차이다. 클라이언트 검사는 문서와 맞다. 서버 검사가 느슨한 것을 받아들일지는 Q-03이었다. 소유자는 클라이언트 today를 요청에 싣기로 결정했고(2026-11-22), 리드는 그 today를 기기 시간대로 바꿨다(2026-11-25). 요청이 보내는 중에 기기 자정을 넘기면 찍은 today가 하루 늦기 때문이다. 서버는 반영했고(2026-11-25), iOS가 시간대를 보내는 것은 아직이다(SR-006).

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
- 갱신(2026-11-22): 소유자 결정으로 iOS `shiftWithChain`도 서버처럼 Custom Todo 하나를 pinned로 옮긴다(SR-062, SR-067). iOS `shiftSolo`는 여전히 빈 배열이다.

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
- **문서가 맞는 곳**: `docs/data-model-decisions.md` :325(복원 때 baseline 재계산)는 Q-07과 같다. 저장 쓰기와 낙관적 로컬 전이 모두 반영됐다(SR-095). `docs/data-model-decisions.md` :543(되돌리기 확인 dialog)은 Q-12와 같다(SR-097, 코드 반영). `docs/data-model-implementation-gap-report.md` MI-09(지난 Guide 항목 제외)는 Q-11과 같다(SR-029, 코드 반영).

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
- **D-4 Node의 today**: 서버 callable은 요청의 `time_zone`으로 평가하는 순간의 날짜를 구하고, 없으면 UTC−12 날짜를 쓴다(SR-006). Node 어댑터는 trace today가 나오는 서버 시각과 시간대를 `commitChainShift`에 넘기고, 범위 밖 today는 읽을 수 없는 시간대로 보낸다(`functions/test/formal-replay-harness.js`).
- **D-5 done 대상**: Node는 done 대상 이동을 `target_not_pending`으로 거부한다. Swift도 연쇄·단독·Custom 이동 모두 거부한다(`targetNotPending`, SR-045, 발견 B-1은 2026-11-24에 고쳤다).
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
- **코드**: 미반영. `parentodo-ios/Parentodo/Sources/ViewModels/NewEditViewModel+Saving.swift:102`, `functions/src/lifecycle-selection.js:64`, `functions/src/custom-todos.js:68`, `parentodo-ios/firestore.rules:646`, `parentodo-ios/Parentodo/Sources/Repositories/TodoRepositoryCustomTodoEdit.swift:125`, `parentodo-ios/Parentodo/Sources/Models/DateSelection.swift:151`.

### Q-02 기한 지난 Todo를 조금만 미는 이동은 거부한다

- **결정**: 1. 결과(또는 연쇄 뒤 Todo)가 여전히 과거인 이동은 지금처럼 거부한다.
- **기각**: 2(앞으로 미는 이동은 과거로 남아도 허용), 3(거부 대신 "오늘로 옮기기" 제안).
- **적용 규칙**: SR-080, SR-081.
- **코드**: 결정과 같다(`functions/src/lifecycle-shift.js:293`, `parentodo-ios/Parentodo/Sources/ViewModels/ScheduleEditViewModel+Feasibility.swift:31`).

### Q-03 이동의 today는 클라이언트 civil today이고, 서버가 ±1일 안인지 확인한다

- **결정**: 2. 이동 요청에 클라이언트 civil today를 싣고, 서버는 서버 날짜 ±1일 안일 때만 받아 그 today로 검사한다.
- **변경 (2026-11-25, 리드)**: 요청은 today 대신 기기 시간대(`time_zone`, IANA id)를 싣고, 서버는 요청을 평가하는 순간에 그 시간대로 today를 구한다. 찍은 today는 보내는 중에 기기 자정을 넘기면 하루 늦다(SR-006 "이유").
- **기각**: 1(서버는 UTC−12로 느슨하게 둔다), 3(가족 시간대 `Family.timeZone`).
- **적용 규칙**: SR-006, SR-080, SR-102, C-04.
- **코드**: 서버 반영(2026-11-25, 레인 fix/server-q03-zone): `functions/src/chain-shift.js:148`이 `shiftCivilToday`(`functions/src/client-civil-today.js`)로 요청의 시간대에서 평가 시각의 today를 구한다. 시간대가 없는 요청은 SR-029와 같은 전환 규칙으로 UTC−12 날을 쓴다(SR-006). iOS 미반영: `parentodo-ios/Parentodo/Sources/Models/TodoMutationOperation.swift:96`, `parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIMethods.swift:26`. Custom Todo 선택의 today(±2일, SR-034)는 이 결정의 범위가 아니다.

### Q-04 anchor를 모르는 Guide Todo의 반복 월 이동 드리프트를 받아들인다

- **결정**: 1. anchor backfill이 끝날 때까지의 과도기 동작으로 받아들인다.
- **기각**: 2(첫 이동 때 이동 전 baseline을 기억), 3(anchor 없는 Guide Todo에 월 이동 금지).
- **적용 규칙**: SR-041, C-02.
- **코드**: 결정과 같다.

### Q-05 "이것만 고정 + 이후 일정도 같이 밀기" 조합은 만들지 않는다

- **결정**: 1. 조합을 없앤다. 서버는 pinned 연쇄 경로를 거부한다.
- **기각**: 2(시작 Todo는 고정하고 뒤 Todo는 움직인 일수만큼 옮김), 3(지금처럼 둔다).
- **적용 규칙**: SR-065.
- **코드**: 반영(2026-11-25, issue #105). `functions/src/chain-shift.js:52-53`.

### Q-06 `occurred_on`은 오늘까지만 허용한다

- **결정**: 2. 미래 날짜를 막는다. 과거 날짜는 허용한다.
- **기각**: 1(제한 없음), 3(미래는 막고, window에서 크게 벗어나면 확인).
- **적용 규칙**: SR-090.
- **코드**: iOS는 같다(화면 `parentodo-ios/Parentodo/Sources/Views/Main/TodoCompletionDateSheet.swift`, 쓰기 전 검사 `TodoUpdateMutationValidator.validateOccurredOn`). Rules는 미반영(`parentodo-ios/firestore.rules:535`).

### Q-07 복원은 현재 anchor로 baseline을 다시 계산한다

- **결정**: 2. §2.2 규칙으로 다시 계산한다(pinned 제외, 사용자 이동 delta 유지).
- **기각**: 1(상태만 되돌린다), 3(복원 뒤 Rescheduling 패널로 보낸다).
- **적용 규칙**: SR-095, C-03.
- **코드**: 반영. 저장 쓰기는 `functions/src/restore-window.js:25`, `parentodo-ios/Parentodo/Sources/Repositories/TodoRestoreWindow.swift:25`, `parentodo-ios/firestore.rules:489`. 낙관적 로컬 전이는 `parentodo-ios/Parentodo/Sources/Models/TodoStatusTransitionServiceTransitionFactory.swift:51`(SR-095).

### Q-08 늦게 배출된 week Custom Todo는 고른 주의 window로 고정한다

- **결정**: 2. 사용자가 고른 주의 미리보기 window를 pinned window로 만든다. 그 window가 과거면 Q-01(SR-074)을 적용한다.
- **기각**: 1(지금처럼 거부하고 알림), 3(배출하는 날의 이번 주·다음 주로 다시 계산).
- **적용 규칙**: SR-073, SR-074.
- **코드**: 반영(SR-073 week 경로, `functions/test/custom-todos.test.js`, `parentodo-ios/ParentodoTests/CustomTodoWeekDrainTests.swift`, `parentodo-ios/ParentodoTests/CustomTodoPinnedWeekRequestTests.swift`). 그날로 다시 고정하는 day 선택의 과거 거부는 SR-074와 함께 남는다.

### Q-09 늦게 배출되어 과거가 된 이동은 거부하고, 이유를 정확히 알린다

- **결정**: 1. 거부한다. iOS는 "다른 기기의 수정" 대신 "과거 일정이라 옮기지 않았다"로 알린다.
- **기각**: 2(배출 시점에 오늘로 맞춰 옮김), 3(오프라인 이동은 서버 과거 검사를 건너뜀).
- **적용 규칙**: SR-083, SR-102.
- **코드**: 거부는 같다. 알림도 반영(SR-083, `parentodo-ios/ParentodoTests/ScheduleInPastRejectionTests.swift`). Rules 에뮬레이터 확인은 했다(`scripts/verify/rules-test-operation-drains.js`). Rules 선배포가 남는다(SR-083 배포 순서).

### Q-10 Custom Todo의 월·연 이동은 window 길이(일수)를 지킨다 (새 parity 질문)

- **결정**: iOS 방식. 시작일은 월 규칙으로 옮기고 window 길이는 일수로 지킨다. 서버를 고친다.
- **보완 (2026-11-22, 설계 검토)**: 새 시작일이 1일이고 이전 window가 한 달 전체면 새 달 전체를 쓴다(모양 규칙, 스테퍼·날짜 선택·연 offset 모두). wire는 바꾸지 않는다. 이 경우는 iOS도 고친다.
- **기각**: 서버 방식(끝에도 월 규칙을 따로 적용).
- **적용 규칙**: SR-075, SR-071, SR-067.
- **코드**: 서버는 결정과 같다(`functions/src/lifecycle-shift.js` `planChainShiftCommit`, fix/server-custom-month). parity `custom-month-end` 9개 vector가 이제 iOS 값이다. 한 달 전체 예외도 iOS에 반영했다(SR-075, `fix/ios-shift-rules`).

### Q-11 Guide 추가 때 오늘 이전에 끝난 항목은 만들지 않는다

- **결정**: 1. `window_end < today`인 항목은 만들지 않는다. 화면 문구·Figma와 같다. 저장 개수 표시도 이 기준에 맞춘다.
- **기각**: 2(지금처럼 모두 만들고 화면 문구를 고친다), 3(만들지 않되 기준을 화면과 같은 `window_start < today`로 한다).
- **적용 규칙**: SR-029.
- **코드**: 반영(SR-029, `parentodo-ios/ParentodoTests/GuideCreationEndedItemsTests.swift`, 보내는 날 기준은 `GuideCreationDrainTodayTests.swift`). Guide 업그레이드 경로도 반영(SR-029 "Guide 업그레이드", F16). 업그레이드 요청은 앱의 civil today로 판단하고, critical-upgrade trigger는 UTC−12 기준 today로 판단한다.

### Q-12 되돌리기로 최소 간격 위반이 생기면 확인 dialog를 먼저 띄운다

- **결정**: 2. 결정 로그(`docs/data-model-decisions.md` :543)대로 확인 dialog를 더한다.
- **기각**: 1(지금처럼 배지만 보인다).
- **적용 규칙**: SR-097, SR-047.
- **코드**: 반영(SR-097, `parentodo-ios/ParentodoTests/RevertIntervalConfirmationTests.swift`).

### 설계 검토 결정 (2026-11-22, 달력·M-GUIDE·M-ANCHOR)

- **결정**: 지원 날짜 범위 1900-2100을 입력과 출력 모두에서 검사한다. 한 달 전체 Custom Todo 모양 규칙. SR-014 단일 clamp(규칙이 계약, iOS 이중 clamp가 결함). `weekOfMonth`는 SR-013 문장대로(base 당일이 target 주 안이면 그날에서 시작, 1주차는 1일이 든 부분 주). anchor를 모르는 Guide Todo의 월말 늘어남은 SR-042대로 둔다(달력 oracle O-1, 기본값으로 확정, golden G32).
- **적용 규칙**: SR-001, SR-008, SR-014, SR-042, SR-075, Q-10.
- **코드**: 미반영(각 규칙의 코드 미반영, CS1-CS5). SR-042는 결정과 같다. SR-075는 서버(fix/server-custom-month)와 iOS(fix/ios-shift-rules) 모두 반영했다. SR-013의 `weekOfMonth` 시작일 수정은 M-GUIDE 설계의 범위다.
- **추가 결정 (2026-11-22, 달력 oracle 질문 분류 뒤)**: G36 — anchor를 아는 Guide Todo의 월·연 이동은 규칙과 합산 offset으로 다시 계산하고 하루짜리는 하루로 남는다. SR-042의 월말 늘어남은 저장 경로에만 쓴다(SR-023, SR-042). O-2 — 보관 후 purge된 Guide Todo는 끝나지 않은 window면 재구독·업그레이드에서 pending으로 다시 생길 수 있고 묘비는 없다(SR-026). 번들 빈틈 — `{month}` target은 무효(번들 검증에서 거부, SR-013), 2월 29일 입학일 anchor는 단일 clamp(SR-021·SR-025), duration의 주는 7일이고 `weekOfMonth` duration은 무효(SR-012). 질문 분류 A-3 — `weekOfMonth` 1주차는 그 달 1일부터다(SR-013).
- **추가 결정 (2026-11-25, 소유자)**: anchor를 아는 Guide Todo의 일·주 이동은 일수를 유지한다. 양끝을 같은 일수만큼 옮긴다(2027-01-30..02-27 + 1일 → 01-31..02-28, golden G47, SR-023). 서버와 iOS는 이미 결정과 같다.

## OPEN QUESTIONS (소유자 판단 필요)

Q-01..Q-12는 모두 위 "결정됨 (2026-11-22)"에 있다. SR-029의 "모든 항목이 끝난 Guide 추가"는 소유자가 S-6으로 결정했고 코드에 반영했다. 구현 레인이 정할 세부(구형 클라이언트의 today 없는 요청, Rules의 today 기준)는 각 규칙의 코드 미반영에 적었다.
