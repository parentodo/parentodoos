# Guide shift UTC mirror delta2 리뷰 (2026-11-14)

## 범위
- worktree `shiftfix-api`, `git diff cb605258..HEAD` (커밋 5개). 변경은 pin 테스트 1개와 문서 4개뿐이고 production 코드는 바뀌지 않았다.
- 이전 delta 리뷰 blocker 2건과 NIT 1건만 판정했다. 리뷰어는 저자가 아니다.

## 실행한 명령과 출력
1. `cd functions && node --test test/lifecycle.test.js` -> tests 46, pass 46, fail 0.
2. `cd functions && npm test` -> tests 87, pass 87, fail 0.
3. `node scripts/verify/check-modularity.js` -> `[modularity] every file is inside its domain budget`, exit 0.
4. build slot pin suite(`-only-testing:ParentodoTests/ScheduleShiftReplayPinTests`) -> `Executed 11 tests, with 0 failures`, `EXECUTED=11 RESULT=pass`. 사용한 시뮬레이터 `2CE37C3E`는 `xcrun simctl shutdown`으로 종료했다.
5. 독립 대조(`/tmp/shiftred`): HEAD의 `ScheduleShiftReplay.swift`와 HEAD에서 추출한 `ScheduleResolver.resolve`/`alignedStart`를 컴파일해 TZ별로 비교했다.
   - pin1: 구 baseline +1M `2024-08-10..08-24`, 미러 `2024-07-10..07-24` (LA/UTC/서울 모두).
   - pin2: LA 구 baseline `2026-02-28` -> `2026-03-28`, 미러 `2026-03-01` -> `2026-04-01`. UTC/서울 구 baseline은 `2026-03-01` -> `2026-04-01`.
6. 서버 `resolveWindow` 같은 입력: `2024-07-10..07-24`, `2026-04-01`. 미러 기대값과 같다.
7. 저자 red 로그 `/tmp/red-newpins3.log`: `Executed 11 tests, with 3 failures`; `2024-08-10` vs `2024-07-10`, `2024-08-24` vs `2024-07-24`, `2026-03-28` vs `2026-04-01`; `EXECUTED=11 RESULT=fail`. 기록과 일치한다.

## blocker별 판정
1. target-rule pin — 해결. anchor `2016-06-15`는 base day 15 > target day 10이라 구 resolver가 `2024-08-10`을 낸다. TZ와 무관하게 red다.
2. UTC pin — 해결(조건부). `shiftChain`을 지나고, 이 머신(LA)에서 구 baseline이 `2026-03-28`로 단언과 다르다. red/green 증거도 일치한다.

## 발견
- BLOCKER: 없음.
- NIT — UTC pin은 host TZ에 의존한다. 테스트와 build script가 TZ를 고정하지 않아 UTC/서울 머신에서는 구 baseline도 `2026-04-01`이라 call-site revert를 잡지 못한다(위 5번). 이 머신에서는 red이므로 차단하지 않는다. 고정이 필요하면 build slot에서 `TZ=America/Los_Angeles`를 넘기거나 테스트에서 달력을 주입한다.
- NIT — `docs/architecture/ScheduleShiftService.md:21`의 "production `Sources`에서 `resolveWindow` 호출자는 없다"는 틀렸다. `FamilyDataStore+Presentation.swift:169`의 `windowResolution`이 호출한다(그 wrapper의 production 호출자는 없고 테스트만 쓴다). `resolve` 호출자 이름(`guideTodoCreate`, `resolvedItems`)은 정확하다.
- NIT — `ScheduleShiftReplayPinTests.swift`의 `type_body_length`가 213/200이다(이전 206). build lint 범위 밖이고 테스트 파일 상한 400줄이라 게이트는 아니다.

## 실행하지 못한 것
- 리포 파일 수정 금지 조건이라 코드를 revert한 XCTest red는 직접 돌리지 않았다. 저자 red 로그와 /tmp 추출 컴파일로 대체 확인했다.
- Firebase emulator 통합 테스트(`npm run test:emulator`): 미실행. 이전 리뷰와 같은 환경 제약이다.

VERDICT: APPROVE
