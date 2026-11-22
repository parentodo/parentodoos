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
- 완료 기록(`occurredOn`)과 최소 간격 배지(`intervalStatus`)의 규칙: [[policies/domain/schedule-shift-rules]] SR-090~SR-094.
- `renderIdentity`는 `id|windowStart|windowEnd|sortOrder|status`를 합친 합성 키로, ForEach에서 스케줄 변경 시 row를 강제로 재생성한다.
- `sortOrder`는 생성·디코드 시 명시적으로 제공되는 구독 내 순서 축이다. 이동과 `sortOrder`, 같은 `windowStart`의 연쇄 순서: [[policies/domain/schedule-shift-rules]] SR-044, SR-061.
