# ScheduleShiftService

**Kind:** Service
**Source:** parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift

2026-11-02 `53bec87`에서 이동 범위와 순서 보존을 정적으로 확인했다. 저장 및 UI 경로는 확인하지 않았다. [이전 원문](../archive/superseded/2026-11-02/architecture/ScheduleShiftService.md)은 역사 기록이다.

## Responsibility

Todo 일정 이동 로직을 순수 함수로 구현한다. 연동 이동(`shiftWithChain`), 단독 이동(`shiftSolo`), 커스텀 Todo 이동(`shiftCustomTodo`)을 담당한다.

## Key relationships

- [[policies/domain/two-track-reminder-strategy]]
- [[architecture/RescheduleCoordinator]]
- [[architecture/FamilyDataStore]]

## Notes

- `shiftWithChain`은 같은 Guide와 subscription의 active Todo 중 대상부터 `windowStart`, `createdAt`, ID 순서로 뒤에 있는 Todo를 이동한다. 날짜가 과거라는 이유로 제외하지 않는다.
- 단독 및 연쇄 이동은 `sortOrder`를 보존한다. 연쇄 이동에서 기존 `pinned` intent는 이동된 `pinned`로 유지된다.
- `windowStartThenCreatedAt` comparator는 windowStart → createdAt → id 순으로 결정론적 정렬을 보장한다.
