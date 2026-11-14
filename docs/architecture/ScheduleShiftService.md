# ScheduleShiftService

**Kind:** Service
**Source:** parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift

2026-11-14 `shiftfix-api` 레인에서 이동 의도와 윈도 재현 계약을 다시 고정했다. 설계 근거와 선택지 비교는 [[plans/design/2026-11-14-guide-shift-replay-design]]에 있다.

## Responsibility

Todo 일정 이동 로직을 순수 함수로 구현한다. 연동 이동(`shiftWithChain`), 단독 이동(`shiftSolo`), 커스텀 Todo 이동(`shiftCustomTodo`)을 담당한다.

## Key relationships

- [[policies/domain/two-track-reminder-strategy]]
- [[architecture/RescheduleCoordinator]]
- [[architecture/FamilyDataStore]]

## Notes

- 불변식: pending이고 pinned가 아닌 Guide Todo에서 `resolveWindow(anchor, schedule_rule, shift_intent.offset)`은 저장된 윈도와 같아야 한다. `shiftWithChain`/`shiftSolo`는 `anchorDates`(todo id → Member anchor)를 받아 윈도를 baseline + 누적 offset으로 다시 계산한다. baseline은 `ScheduleShiftReplay`(서버 `resolveWindow`의 UTC mirror)로 구한다. 서버 `functions/src/lifecycle-shift.js`도 같은 입력으로 같은 결과를 낸다.
- `shiftWithChain`은 같은 Guide, 같은 subscription, 같은 `subject_member_id`의 active Todo 중 대상부터 `windowStart` → `sortOrder` → ID(codepoint) 순서로 뒤에 있는 Todo를 이동한다. 날짜가 과거라는 이유로 제외하지 않는다.
- 단독 및 연쇄 이동은 `sortOrder`를 보존한다. 연쇄 이동에서 기존 `pinned` intent는 이동된 `pinned`로 유지된다.
- `soloRelative`가 pinned Todo를 만나면 pinned 윈도에 delta를 적용한 뒤 baseline에서 그 시작일까지의 일수를 relativeOffset으로 저장한다. pinned 결과는 anchor 재계산 대상이 아니므로 서버에서 `anchor_offset`을 `null`로 쓴다.
- monthPortion(`early`/`mid`/`late`)은 연/월 성분을 기준 월에 먼저 적용한 뒤 portion을 다시 구한다. late Feb +1M은 `03-21..03-31`이 된다.
- `windowStartThenSortOrder` 비교는 windowStart → sortOrder → id 오름차순이고, 문자열 비교는 codepoint 순서다. 서버 `sortChainCandidates`도 같은 순서를 쓴다.
- `ScheduleResolver.resolveWindow`는 저장된 윈도를 표시용으로 재해석하는 기존 경로다. `ScheduleResolver.resolve`는 Guide 생성·상세 표시 경로에서 쓰인다. shift 경로는 이 resolver를 쓰지 않고 `ScheduleShiftReplay`를 쓴다. `FamilyDataStore.windowResolution`이 `resolveWindow`를 호출하지만 그 wrapper의 production 호출자는 없다(테스트만 사용). 표시는 저장된 `windowStart`/`windowEnd`를 쓰고 shift 결과는 서버 authoritative row로 덮인다.
- `ScheduleShiftReplay`는 shift 경로 전용 UTC resolver다. device timezone과 `alignedStart`를 쓰는 `ScheduleResolver`와 달리 서버의 `alignTarget`/`addCalendarComponents` 의미를 그대로 따른다. 두 resolver를 합치지 말 것.
