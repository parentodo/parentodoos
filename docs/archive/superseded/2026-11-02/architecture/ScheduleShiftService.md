# ScheduleShiftService

**Kind:** Service
**Source:** parentodo-ios/Parentodo/Sources/Models/ScheduleShiftService.swift

## Responsibility

할일 일정 이동 로직을 순수 함수로 구현한다. 사이드 이펙트 없이 변경된 `Todo` 배열만 반환한다. 연동 이동(`shiftWithChain`), 단독 이동(`shiftSolo`), 커스텀 할일 이동(`shiftCustomTodo`), Guide 전체 `sortOrder` 재배정을 담당한다.

## Key relationships

- [[policies/domain/two-track-reminder-strategy]]
- [[architecture/RescheduleCoordinator]]
- [[architecture/FamilyDataStore]]

## Notes

- `shiftWithChain`은 과거 아이템도 체인에 포함한다. 사용자가 과거 아이템을 이동할 때 자신이 제외되는 버그를 수정하면서 도입된 규칙이다.
- `reassignSortOrder`는 shift 후 Guide 내 모든 open 할일에 `windowStart` 오름차순으로 1-based `sortOrder`를 재배정한다. 변경 없는 멤버도 포함해 반환한다.
- `verifySortOrderMatchesWindowStart`는 post-condition 검증 함수다. `assert`로 개발 빌드에서 invariant 위반을 즉시 감지한다.
- `windowStartThenCreatedAt` comparator는 windowStart → createdAt → id 순으로 결정론적 정렬을 보장한다.
