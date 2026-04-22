# Todo

**Kind:** Model
**Source:** parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift

## Responsibility

Firestore `todos` 컬렉션의 개별 문서를 Swift 값 타입으로 표현한다. Guide에서 생성된 할일과 사용자 직접 생성한 커스텀 할일 모두 이 타입으로 표현된다. `guideId == nil`이면 커스텀 할일이다.

## Key relationships

- [[parentodo-master-document]]
- [[architecture/TodoRepository]]
- [[architecture/Guide]]
- [[architecture/ScheduleShiftService]]

## Notes

- `taskType == nil`이면 `TrackClassifier`가 Track 2(Briefing)으로 라우팅한다. 레거시 할일의 안전 기본값.
- `renderIdentity`는 `windowStart|windowEnd|userDeltaDays|sortOrder|status`를 합친 합성 키로, ForEach에서 스케줄 변경 시 row를 강제로 재생성한다.
- `sortOrder`의 기본값은 `Int.max`(마이그레이션 전 문서)로, 다음 shift 시 1-based 재배정이 이루어진다. `0`으로 기본값을 주면 invariant 위반이 발생한다.
- `createdAt`은 `windowStart`가 동일한 경우 `sortOrder` 결정의 타이브레이커로 쓰인다.
