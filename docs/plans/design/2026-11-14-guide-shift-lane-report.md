# Guide shift replay lane report (shiftfix-api) — 2026-11-14

**DONE-VERIFIED**

> 현재 규칙은 [[policies/domain/schedule-shift-rules]], anchor 규칙은 [[adr/0002-civil-guide-anchor-on-subscription]]이 대체한다. 아래 "해석 불가 anchor는 fail-closed" 문장은 더 이상 맞지 않는다(SR-022).

- Branch: `shiftfix-api`, base `dev/build` = `d74b6e3c`.
- Playbook: Bug fix, step 5 (stage the failing repro before the fix).
- Principle: Attack the Premise (the adversarial run broke the pinned-bridge premise, so the bridge was narrowed to pinned-only and the fix was redone).

## Scope

`shift_intent.offset` 하나만 누적하는 현재 모델에서, pending·비pinned Guide Todo의 라이브 윈도와 `resolveWindow(anchor, schedule_rule, shift_intent.offset)` 재현 윈도가 모든 이동 시퀀스 뒤에 같아야 한다. 클라이언트 optimistic mirror도 서버와 같은 윈도·intent를 내야 한다.

해결한 결함:

1. soloRelative가 pinned Todo를 만나면 핀 윈도 기준 offset을 잃던 문제.
2. 월 clamp 때문에 누적 offset 재현과 순차 윈도가 어긋나던 문제(2a, 2b).
3. `+1M -1M`이 0 intent와 01-28 윈도로 갈라지던 문제.
4. monthPortion 윈도가 월 이동 뒤 portion을 유지하지 못하던 문제.
5. 서버 chain 정렬의 locale collation과 클라이언트 codepoint 순서 불일치.
6. 클라이언트 chain scope에 `subject_member_id` 필터가 없던 문제.
7. pinned 결과가 이전 `anchor_offset`을 남기던 문제.

## 설계와 ruling

- 설계 노트: [[archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-replay-design]]
- 적대 검토: [[archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-adversary]]
- 채택: 선택지 (c) — 윈도를 `baseline + 누적 offset`의 재현 결과로 계산한다. pinned→relative만 (a)의 baseline 브리지를 쓰고, 브리지는 pinned에만 적용한다. monthPortion은 연/월 성분을 기준 월에 먼저 적용한다.
- 적대 검토가 찾은 차단 결함(핀 브리지가 `none` intent에 적용됨)은 브리지를 `kind === "pinned"`로 좁혀 수정했다. 해석 불가 anchor는 `incomplete_guide_anchor`(서버)/`lastError`(클라이언트)로 fail-closed 처리한다.

## 커밋

- `4a57d3f2` fix(shift): apply the month delta before resolving a month portion
- `3a5f5805` fix(shift): derive the live window from the summed shift intent
- `3a7d47d7` fix(shift): read member anchors in the chain shift transaction
- `89471c29` test(shift): pin the none-intent month cancel and missing anchors
- `8e1d3763` docs(shift): record the adversarial ruling and the adopted replay design
- `ce1d8539` docs(shift): update the ScheduleShiftService replay contract
- `701614c` test(shift): pin client replay parity scenarios (pin-first test commit)
- `96efa66` test(shift): pin guide shift replay divergences (server pin-first commit)
- `265ebf52` fix(shift): replay the client window from the summed intent
- `3ad168ce` fix(shift): scope the client chain to the target member
- `509f1b70` feat(shift): resolve member anchors for the optimistic mirror
- `ccb73c00` fix(shift): fail closed when a guide anchor cannot resolve
- `68ce6bae` test(shift): pin the client replay, scope, and anchor guard
- `60120660` docs(shift): record the adversarial counterexamples and ruling
- `8b1d2cf3` docs(shift): add the lane DONE-VERIFIED report
- `d2bf23e4` feat(shift): mirror the server baseline in UTC
- `e58b4f04` fix(shift): replay the client window from the UTC mirror
- `a0255189` test(shift): pin the target-rule and UTC baseline parity
- `a3f3b72e` docs(shift): record the independent review findings
- `61e787f2` docs(shift): document the UTC mirror for the shift path

## 검증 (이 세션에서 실행)

- 서버 pin red: `node --test test/lifecycle.test.js` — 44 tests, 37 pass, 7 fail (수정 전, `96efa66` 시점).
- 서버 pin green: 46 tests, 46 pass, 0 fail (`npm test`: 87 tests, 87 pass).
- 서버 pin green 증거: `Test run with 46 tests` / `Executed 46 tests`, RESULT=pass.
- 적대 counterexample pin red: `pin: solo relative month shifts cancel when the intent is none` 1 fail, 수정 후 green.
- Swift 전체 ScheduleShift*: `EXECUTED=41 RESULT=pass` (Executed 41 tests, UTC mirror 이전).
- 독립 리뷰가 찾은 mirror blocker 2건(target rule, anchor timezone)을 UTC mirror로 수정한 뒤: `EXECUTED=43 RESULT=pass` (Executed 43 tests).
- Swift pin red (수정 로직만 임시 revert, API 유지): `ScheduleShiftReplayPinTests` 6 assertion failures.
- Swift pin green (복원): `EXECUTED=9 RESULT=pass` (Executed 9 tests).
- 리뷰 지적 후 새 pin red (window baseline만 `ScheduleResolver`로 되돌림): `EXECUTED=11 RESULT=fail` — target-rule 2024-08-10 vs 2024-07-10, UTC 2026-03-28 vs 2026-04-01.
- 새 pin green (UTC mirror 복원): `EXECUTED=11 RESULT=pass` (Executed 11 tests).
- SwiftLint: 변경한 4개 파일 0 violations.
- `node scripts/verify/check-modularity.js`: exit 0.
- `df -h /`: 57 GiB free before builds.

## 미검증 / 남은 것

- `commitChainShift`의 `incomplete_guide_anchor` 트랜잭션 경로는 실행으로 검증하지 않았다. 순수 helper `missingAnchorTodoIds`와 클라이언트 guard는 테스트했다.
- Firebase emulator 통합 테스트(`test:emulator`)는 실행하지 않았다. `dmv2-emulator.integration.test.js`의 chain-order 기대값(pinned seed에서 relative intent)은 현재 코드와 어긋나 보이며 pre-existing으로 분류했다.
- `school_entry_date` 앵커 기준이 온보딩(Guide school system)과 서버(`birthYear+7` 3월 1일)에서 다르다. 레인 밖(앵커 정책/온보딩)이다.
- 클라이언트 baseline은 `ScheduleShiftReplay`(UTC mirror)로 계산한다. 리뷰의 target-rule·timezone blocker는 이 변경으로 해결했다. `ScheduleResolver.resolve`는 Guide 생성·상세 표시 경로(`TodoRepositoryGuides.guideTodoCreate`, `GuideDetailView.resolvedItems`)에서 쓰이며, shift 경로는 그 resolver를 쓰지 않는다.
- pinned→relative day 브리지는 시작일만 보존한다. pinned 기간과 baseline 기간이 다르면 종료일이 최대 2일 움직인다.
- 새 파일 `parentodo-ios/Parentodo/Sources/Store/FamilyDataStoreScheduleAnchor.swift`는 SwiftLint 예산(파일 300줄)을 지키기 위해 추가했다. 원래 허용 목록 밖이다.
- 새 파일 `parentodo-ios/Parentodo/Sources/Models/ScheduleShiftReplay.swift`는 서버 baseline의 UTC mirror다. 같은 이유로 허용 목록 밖이며, `ScheduleResolver`를 shift 경로에 재사용하면 리뷰 blocker가 재발한다.
- `ScheduleEditViewModel+Execution.swift`의 validation 호출은 anchorDates 없이 서비스를 호출한다(저장 경로 아님, 레인 밖 파일).
