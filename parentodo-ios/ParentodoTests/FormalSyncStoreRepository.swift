import Foundation
@testable import Parentodo

/// The repository a replayed FamilyDataStore holds: the real TodoRepository, with three changes at the edge of the
/// replay. The chain shift's result waits at a hold before it returns to the store, so StoreResult is its own model
/// step. Todos reach the store through the sync storage's listener and the real Todo decoder; the guideSubscriptions
/// listener and the TodoGenerationListenerState join are not replayed (they stay on Firestore). Members are the
/// scenario's; Guides are none.
@MainActor
final class FormalSyncStoreRepository: TodoRepositoryProtocol {
    let base: TodoRepository
    let holds: FormalSyncHolds
    let members: [FamilyMemberInfo]

    init(base: TodoRepository, holds: FormalSyncHolds, members: [FamilyMemberInfo]) {
        self.base = base
        self.holds = holds
        self.members = members
    }

    func shiftTodosWithChainCommitted(familyId: String, payload: TodoScheduleShiftPayload) async throws -> [Todo] {
        let result: Result<[Todo], any Error>
        do {
            result = .success(try await base.shiftTodosWithChainCommitted(familyId: familyId, payload: payload))
        } catch {
            result = .failure(error)
        }
        _ = await holds.wait(.store, operationId: nil)
        return try result.get()
    }

    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle? {
        listenToTodos(familyId: familyId, onChange: onChange, onListenerEvent: { _ in })
    }

    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void
    ) -> ListenerHandle? {
        let base = base
        return base.syncStorage.listenTodos(
            familyId: familyId,
            onChange: { rows in onChange(base.projectedTodos(documents: rows, activeGenerationBySubscription: [:])) },
            onError: { _ in }
        )
    }

    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] { members }
    func fetchMembersFromServer(familyId: String) async throws -> [FamilyMemberInfo] { members }
    func fetchGuides(familyId: String) async throws -> [GuideRecord] { [] }

    func createFromGuide(
        familyId: String, guide: Guide, memberId: String, anchorDate: Date, actorMemberId: String
    ) async throws {
        try await base.createFromGuide(
            familyId: familyId, guide: guide, memberId: memberId, anchorDate: anchorDate, actorMemberId: actorMemberId
        )
    }

    func queueGuideCreate(
        familyId: String, guide: Guide, memberId: String, anchorDate: Date, actorMemberId: String
    ) async throws -> TodoGuideCreateProjection {
        try await base.queueGuideCreate(
            familyId: familyId, guide: guide, memberId: memberId, anchorDate: anchorDate, actorMemberId: actorMemberId
        )
    }

    func loadOperations(familyId: String) async throws -> [TodoMutationOperation] {
        try await base.loadOperations(familyId: familyId)
    }

    func listenToOperations(
        familyId: String, onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? {
        base.listenToOperations(familyId: familyId, onChange: onChange)
    }

    func drainOperations(familyId: String) async { await base.drainOperations(familyId: familyId) }
    func fetchTodos(familyId: String) async throws -> [Todo] { try await base.fetchTodos(familyId: familyId) }

    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo] {
        try await base.fetchOverduePendingTodos(familyId: familyId, today: today)
    }

    func toggleTodoStatus(
        familyId: String, todoId: String, currentStatus: TodoStatus, actorMemberId: String, occurredOn: String?
    ) async throws {
        try await base.toggleTodoStatus(
            familyId: familyId, todoId: todoId, currentStatus: currentStatus, actorMemberId: actorMemberId,
            occurredOn: occurredOn
        )
    }

    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await base.undoTodoStatus(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)
    }

    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await base.softDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)
    }

    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await base.archiveTodo(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)
    }

    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await base.restoreTodo(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)
    }

    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await base.undoDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)
    }

    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await base.permanentlyDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)
    }

    func updateCustomTodoDetails(
        familyId: String, todoId: String, title: String, memo: String?, actorMemberId: String
    ) async throws {
        try await base.updateCustomTodoDetails(
            familyId: familyId, todoId: todoId, title: title, memo: memo, actorMemberId: actorMemberId
        )
    }

    func updateCustomTodoDetails(_ edit: TodoDetailsEdit) async throws { try await base.updateCustomTodoDetails(edit) }

    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        try await base.unsubscribeGuide(familyId: familyId, guide: guide)
    }

    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        try await base.approveGuideUpgrade(familyId: familyId, guide: guide, toVersion: toVersion)
    }

    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig {
        try await base.fetchBriefingConfig(familyId: familyId)
    }

    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws {
        try await base.saveBriefingConfig(config, familyId: familyId)
    }

    func createCustomTodos(familyId: String, request: TodoCustomTodoRequest) async throws {
        try await base.createCustomTodos(familyId: familyId, request: request)
    }
}
