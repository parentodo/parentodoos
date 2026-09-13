# TodoRepository

**Kind:** Repository
**Source:** parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift

## Responsibility

Firestore `family/{familyId}/todos` 컬렉션의 CRUD와 실시간 스냅샷 리스너를 담당한다. Guide 일괄 생성, 커스텀 할일 생성, 상태 토글, archive/soft delete/restore/undo/permanent delete, batch update, chain shift, overdue query, Activity feed, task_type 마이그레이션을 제공한다. 구현은 `TodoRepository.swift`의 프로토콜/공통 본체와 `TodoRepository*Repository.swift` extension 파일들로 분리되어 있다.

## Key relationships

- [[policies/architecture/software-architecture]]
- [[architecture/Todo]]
- [[architecture/FamilyDataStore]]

## Notes

- `listenToTodos`는 `FirestoreListenerHandle`을 반환하고, `listenToOperations`는 snapshot callback을 MainActor에서 직렬 전달하는 `OperationListenerHandle`을 반환한다. 호출자(`FamilyDataStore`)가 `deinit`에서 두 핸들을 반드시 `.cancel()`해야 한다. 미호출 시 gRPC 채널 또는 대기 중인 callback이 남아 테스트 프로세스가 300초 타임아웃으로 종료될 수 있다.
- `shiftTodosWithChainTransaction`은 일반 앱 실행에서는 `commitChainShift` Cloud Function callable을 호출해 서버 `runTransaction` 경계에서 `updated_at` precondition과 payload 계약을 검증한다. min-interval은 write 차단 정책이 아니라 `FamilyDataStore.intervalStatus(for:)`의 read-time 파생 상태다. XCTest/failure-injection 경로에서는 동일 entry point가 Firestore `runTransaction` fallback을 사용한다.
- Todo mutation API는 actor member ID를 요구하며, 저장 필드는 `updated_at`/`updated_by`를 기본으로 쓰고 완료 전환 시 `completed_at`/`completed_by`를 함께 관리한다.
- 일반 Todo 읽기는 persistent cache와 snapshot listener를 우선하고, 일반 쓰기는 Firestore latency compensation으로 즉시 listener projection을 갱신한다.
- 서버 경계가 필요한 intent는 `family/{familyId}/operations`에 먼저 queued 상태로 기록한다. Guide 추가는 queued operation의 Todo projection을 즉시 노출한 뒤 iOS transaction이 기존 문서를 수정하지 않고 누락된 subscription/Todo/activity만 생성하며 같은 transaction에서 acknowledge한다.
- queued projection은 생성 대상 전체가 authoritative listener에서 확인될 때까지 유지하며 terminal rejection은 projection rollback과 사용자 오류를 정확히 한 번 발생시킨다.
- `drainOperations`는 현재 인증 사용자 UID가 actor인 queued operation만 처리한다. 이미 drain 중인 Family에 새 요청이 들어오면 pending-drain 표식을 남겼다가 현재 drain이 끝난 뒤 한 번 더 순회한다.
- `sort_order` 기본값은 `Int.max`다. `0`으로 처리하면 1-based invariant를 위반한다.
- `BriefingConfig`의 `withinAMonth` 필드는 Firestore에 없을 수 있으므로 `systemDefault`로 fallback한다.
- Named DB(`parentodo-dev`/`parentodo-prod`)를 사용한다. `UserRepository.databaseName`에서 결정된다.
