> 보관됨 (2026-11-22): 끝난 리뷰 기록. blocker 2건은 현재 코드와 테스트로 해소. 현재 기준: [[policies/domain/schedule-shift-rules]]

# Guide shift UTC mirror delta 리뷰 (2026-11-14)

## 범위

- worktree `shiftfix-api`, delta `8b1d2cf3..HEAD` (커밋 `d2bf23e4`, `e58b4f04`, `a0255189`, `a3f3b72e`, `61e787f2`, `cb605258`). 코드 변경은 Swift 3개 파일과 문서다.
- 이전 리뷰 `[[archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-review]]`의 blocker 2건만 판정했다. 리뷰어는 저자가 아니다.

## 실행한 명령과 출력

1. `cd functions && node --test test/lifecycle.test.js` → tests 46, pass 46, fail 0.
2. `cd functions && npm test` → tests 87, pass 87, fail 0.
3. `node scripts/verify/check-modularity.js` → `[modularity] every file is inside its domain budget`, exit 0.
4. build slot Swift pin suite → `Executed 11 tests, with 0 failures`, `EXECUTED=11 RESULT=pass`. 사용한 시뮬레이터 `01B3A6E4`는 `xcrun simctl shutdown`으로 종료했다.
5. `cd parentodo-ios && swiftlint lint --strict --config .swiftlint.yml` (build scope, 247 files) → 0 violations.
6. 미러 대조: 실제 `ScheduleShiftReplay.swift` + `ScheduleRule.swift`를 `/tmp`에서 컴파일하고 서버 `resolveWindow`와 477개 케이스를 비교 → 날짜 diff 0. target day 10/31, month+day, weekOfMonth, 월말 clamp/rollover, 윤년, portion, 누적 offset 포함. `CivilDatePolicy`/`derivePrecision`/`resolveMonthPortion`은 repo 코드와 같게 옮긴 stub이다.
7. 구 resolver 재현(`8b1d2cf3` 로직, `/tmp`): target pin anchor `2016-06-01` → LA/KST 모두 base `2024-06-10`, +1M `2024-07-10..07-24` (신규 pin 단언과 같다). UTC pin anchor `2026-02-28T15:00Z` → LA `2026-02-28`(통과), KST `2026-03-01`(실패).

## blocker별 판정

1. Target rule: 해결. 미러가 `alignTarget`의 `setUTCMonth`/`setUTCDate` rollover와 `addCalendarComponents`의 clamp를 그대로 재현했고, `DataModelSchedulePolicy.swift`의 두 baseline 호출이 `ScheduleShiftReplay`를 쓴다. 477케이스 0 diff. 단 신규 pin은 이 결함을 재현하지 못한다(발견 1).
2. Anchor timezone: 해결. `CivilDatePolicy.calendar`가 UTC(en_US_POSIX)이고 미러는 이 calendar만 쓴다. `2026-02-28T15:00Z`를 포함한 477케이스 0 diff. 단 신규 pin은 이 환경에서 red가 아니다(발견 2).

## 발견

1. BLOCKER — target-rule pin이 vacuous하다. `test_targetRuleBaselineMatchesTheServer`의 anchor `2016-06-01`은 base day(1) < target day(10)라 구 resolver도 base `2024-06-10`, +1M `2024-07-10..07-24`를 낸다. 분기 조건은 base day > target day다(예: `2016-06-15` → 구 `2024-08-10..08-24`, 서버 `2024-07-10..07-24`). anchor를 `2016-06-15`로 바꾸고 baseline도 단언하라.
2. BLOCKER — UTC pin이 shift 경로를 지나지 않고 TZ를 고정하지 않는다. `ScheduleShiftReplay.baselineWindow`를 직접 호출하므로 `DataModelSchedulePolicy`의 호출부 revert를 잡지 못하고, 이 머신(America/Los_Angeles)에서는 구 resolver도 `2026-02-28`을 내 red가 아니다. `shiftSolo`/`shiftChain`으로 단언하고 테스트 TZ를 `Asia/Seoul`로 고정하라.
3. NIT — delta 문서의 "`ScheduleResolver`는 production 호출자가 없다"는 틀렸다. `TodoRepositoryGuides.guideTodoCreate`(생성)와 `GuideDetailView.resolvedItems`(표시)가 `ScheduleResolver.resolve`를 호출한다. 초기 생성 윈도는 여전히 device TZ resolver를 쓰므로 target rule에서 서버와 갈릴 수 있다(레인 밖, pre-existing).
4. NIT — 테스트 파일까지 lint하면 `type_body_length` 206/200이다. build scope(`Parentodo/Sources`)는 0 violations이고 테스트 파일 상한은 400줄이라 게이트 실패는 아니다.

## 실행하지 못한 것

- Firebase emulator 통합 테스트(`npm run test:emulator`): 미실행. 이전 리뷰와 같은 환경 제약이다.
- 실제 시뮬레이터를 `Asia/Seoul`로 바꾼 pin red 실행: 하지 않았다. 대신 구 resolver 로직을 TZ별로 `/tmp`에서 실행해 확인했다.

VERDICT: REQUEST_CHANGES
