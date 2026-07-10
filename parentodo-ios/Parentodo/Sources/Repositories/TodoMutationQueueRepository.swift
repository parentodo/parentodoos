import Foundation

/// Stable result returned by the server mutation client.
enum TodoMutationResult: Sendable, Equatable {
    case acknowledged(serverActivityId: String?)
    case retryable(code: String, retryAt: Date)
    case conflict(code: String, refetchRequired: Bool)
    case permanent(code: String)
}

protocol TodoServerMutationAPI: Sendable {
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult
}

enum TodoRepositoryMutationError: Error, Sendable {
    case storeUnavailable
}

@MainActor
protocol TodoRepositoryProtocol: Sendable {
    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) async throws
    func fetchTodos(familyId: String) async throws -> [Todo]
    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo]
    func fetchActivityFeed(
        familyId: String,
        startDate: Date,
        endDate: Date,
        limit: Int
    ) async throws -> [TodoActivity]
    func fetchGuides(familyId: String) async throws -> [GuideRecord]
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String
    ) async throws
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws
    func batchUpdateTodos(
        familyId: String,
        updates: [(todoId: String, fields: [String: Any])],
        actorMemberId: String
    ) async throws
    func shiftTodosWithChainTransaction(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        today: String,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [Todo]
    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void
    ) -> ListenerHandle?
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo]
    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws
    func updateTaskTypes(
        familyId: String,
        updates: [(todoId: String, taskType: TaskType)],
        actorMemberId: String
    ) async throws

    // swiftlint:disable:next function_parameter_count
    func createCustomTodos(
        familyId: String,
        title: String,
        memberIds: [String],
        subjectKind: SubjectKind,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?,
        actorMemberId: String
    ) async throws
    func enqueue(_ operation: TodoMutationOperation) throws
    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation?
    func nextReadyMutation(familyId: String, now: Date) throws -> TodoMutationOperation?
    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult
    func clearPendingMutations(familyId: String) throws
}

extension TodoRepositoryProtocol {
    func enqueue(_ operation: TodoMutationOperation) throws {
        throw TodoRepositoryMutationError.storeUnavailable
    }

    func nextQueuedMutation(
        familyId: String,
        todoId: String
    ) throws -> TodoMutationOperation? {
        throw TodoRepositoryMutationError.storeUnavailable
    }

    func nextReadyMutation(
        familyId: String,
        now: Date
    ) throws -> TodoMutationOperation? {
        throw TodoRepositoryMutationError.storeUnavailable
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        throw TodoRepositoryMutationError.storeUnavailable
    }

    func clearPendingMutations(familyId: String) throws {
        throw TodoRepositoryMutationError.storeUnavailable
    }
}

@MainActor
extension TodoRepository {
    func enqueue(_ operation: TodoMutationOperation) throws {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        try mutationStore.append(operation)
    }

    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        return try mutationStore.nextHead(familyId: familyId, todoId: todoId)
    }

    func nextReadyMutation(familyId: String, now: Date) throws -> TodoMutationOperation? {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        return try mutationStore.nextReady(familyId: familyId, now: now)
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        guard let mutationStore, let serverMutationAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        try mutationStore.markInFlight(id: operation.id)
        let result = try await serverMutationAPI.apply(operation)
        try mutationStore.acknowledge(id: operation.id, result: result)
        return result
    }

    func clearPendingMutations(familyId: String) throws {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        try mutationStore.removeFamily(familyId: familyId)
    }
}
