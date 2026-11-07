# Todo

**Kind:** Model
**Source:** `parentodo-ios/Parentodo/Sources/Repositories/TodoRecords.swift`

## Responsibility

Firestore `todos` 컬렉션의 개별 문서를 Swift 값 타입으로 표현한다. Guide에서 생성된 할일과 사용자 직접 생성한 커스텀 할일 모두 이 타입으로 표현된다. `guideId == nil`이면 커스텀 할일이다.

## Key relationships

- [[archive/data-model/legacy/parentodo-master-document]]
- [[architecture/TodoRepository]]
- [[architecture/Guide]]
- [[architecture/ScheduleShiftService]]

## Notes

- `taskType == nil`이면 `TrackClassifier`가 Track 2(Briefing)으로 라우팅한다. 누락된 `task_type`과 레거시 할일의 현재 기본 분류다.
- `occurredOn`은 완료한 실제 수행일을 `YYYY-MM-DD` civil date로 보관하는 기록 전용 필드다. 일정 window나 `shiftIntent` 계산에는 입력하지 않으며, 완료 취소 시 `completedAt`/`completedBy`와 함께 초기화한다.
- `FamilyDataStore.intervalStatus(for:)`는 동일 구독의 Rule Todo pair와 `occurredOn`을 이용해 `satisfied`/`violated`/`unknown`을 read-time에 파생한다. 파생 상태는 Firestore에 저장하지 않는다.
- `renderIdentity`는 `id|windowStart|windowEnd|sortOrder|status`를 합친 합성 키로, ForEach에서 스케줄 변경 시 row를 강제로 재생성한다.
- `sortOrder`는 생성·디코드 시 명시적으로 제공되는 구독 내 순서 축이다. 단독/연쇄 일정 이동은 이 값을 변경하지 않는다.
- `windowStart`가 동일한 항목의 연쇄 범위 정렬은 `sortOrder` 오름차순이며, `sortOrder`가 없으면 `Int.max`로 마지막에 놓고 `id` 오름차순으로 총 순서를 보장한다. `createdAt`은 연쇄 범위 판정에 사용하지 않는다.
