# TodoRepository

**Kind:** Repository
**Source:** parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift

## Responsibility

Firestore `family/{familyId}/todos` 컬렉션의 CRUD와 실시간 스냅샷 리스너를 담당한다. Guide 일괄 생성, 커스텀 할일 생성, 상태 토글, archive/soft delete/restore/undo/permanent delete, batch update, chain shift, overdue query, Activity feed, task_type 마이그레이션을 제공한다. 구현은 `TodoRepository.swift`의 프로토콜/공통 본체와 `TodoRepository*Repository.swift` extension 파일들로 분리되어 있다.

## Key relationships

- [[software-architecture]]
- [[architecture/Todo]]
- [[architecture/FamilyDataStore]]

## Notes

- `listenToTodos`는 `FirestoreListenerHandle`을 반환한다. 호출자(`FamilyDataStore`)가 `deinit`에서 반드시 `.cancel()`을 호출해야 한다. 미호출 시 gRPC 채널이 유지되어 테스트 프로세스가 300초 타임아웃으로 종료된다.
- `shiftTodosWithChainTransaction`은 일반 앱 실행에서는 `commitChainShift` Cloud Function callable을 호출해 서버 batch 경계에서 `updated_at` precondition과 min-interval 정책을 검증한다. XCTest/failure-injection 경로에서는 동일 entry point가 Firestore `runTransaction` fallback을 사용한다.
- Todo mutation API는 actor member ID를 요구하며, 저장 필드는 `updated_at`/`updated_by`를 기본으로 쓰고 완료 전환 시 `completed_at`/`completed_by`를 함께 관리한다.
- `sort_order` 기본값은 `Int.max`다. `0`으로 처리하면 1-based invariant를 위반한다.
- `BriefingConfig`의 `withinAMonth` 필드는 Firestore에 없을 수 있으므로 `systemDefault`로 fallback한다.
- Named DB(`parentodo-dev`/`parentodo-prod`)를 사용한다. `UserRepository.databaseName`에서 결정된다.
