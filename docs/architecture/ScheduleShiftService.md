# ScheduleShiftService

**Kind:** Service
**Source:** parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift

2026-11-14 `shiftfix-api` 레인에서 이동 의도와 윈도 재현 계약을 다시 고정했다. 설계 근거와 선택지 비교는 보관 문서 [[archive/superseded/2026-11-22/plans/design/2026-11-14-guide-shift-replay-design]]에 있다. 이동 규칙의 현재 기준은 [[policies/domain/schedule-shift-rules]]다.

## Responsibility

Todo 일정 이동 로직을 순수 함수로 구현한다. 연동 이동(`shiftWithChain`), 단독 이동(`shiftSolo`), 커스텀 Todo 이동(`shiftCustomTodo`)을 담당한다.

## Key relationships

- [[policies/domain/two-track-reminder-strategy]]
- [[architecture/RescheduleCoordinator]]
- [[architecture/FamilyDataStore]]

## Notes

- 이동 규칙(재계산, 연쇄 범위와 순서, `sortOrder` 보존, intent, pinned 브리지, 월 구간): [[policies/domain/schedule-shift-rules]] SR-023, SR-043, SR-044, SR-051, SR-052, SR-060~SR-066.
- `ScheduleResolver.resolveWindow`는 저장된 윈도를 표시용으로 재해석하는 기존 경로다. `ScheduleResolver.resolve`는 Guide 생성·상세 표시 경로에서 쓰인다. shift 경로는 이 resolver를 쓰지 않고 `ScheduleShiftReplay`를 쓴다. `FamilyDataStore.windowResolution`이 `resolveWindow`를 호출하지만 그 wrapper의 production 호출자는 없다(테스트만 사용). 표시는 저장된 `windowStart`/`windowEnd`를 쓰고 shift 결과는 서버 authoritative row로 덮인다.
- `ScheduleShiftReplay`는 shift 경로 전용 UTC resolver다. device timezone과 `alignedStart`를 쓰는 `ScheduleResolver`와 달리 서버의 `alignTarget`/`addCalendarComponents` 의미를 그대로 따른다. 두 resolver를 합치지 말 것.
