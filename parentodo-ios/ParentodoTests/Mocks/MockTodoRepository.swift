import Foundation
@testable import Parentodo

@MainActor
final class MockTodoRepository: TodoRepositoryProtocol {
    var createTodosCalled = false
    var capturedFamilyId: String?
    var capturedGuideId: String?
    var capturedMemberId: String?

    var stubbedTodos: [Todo] = []
    var fetchTodosCallCount = 0
    var fetchMembersCallCount = 0
    var fetchGuidesCallCount = 0
    var listenToTodosCallCount = 0
    var stubbedActivities: [TodoActivity] = []
    var toggleCalled = false
    var softDeleteCalled = false
    var archiveCalled = false
    var restoreCalled = false
    var restoreTodoError: Error?
    var undoDeleteCalled = false
    var permanentDeleteCalled = false
    var capturedToggleTodoId: String?
    var capturedLifecycleTodoId: String?
    var capturedActorMemberId: String?

    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws {
        createTodosCalled = true
        capturedFamilyId = familyId
        capturedGuideId = guide.id
        capturedMemberId = memberId
        capturedActorMemberId = actorMemberId
    }

    func fetchTodos(familyId: String) async throws -> [Todo] {
        fetchTodosCallCount += 1
        return stubbedTodos
    }

    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo] {
        FamilyDataStore.overduePendingTodos(from: stubbedTodos, today: today)
    }

    func fetchActivityFeed(
        familyId: String,
        startDate: Date,
        endDate: Date,
        limit: Int
    ) async throws -> [TodoActivity] {
        stubbedActivities
            .filter { $0.createdAt >= startDate && $0.createdAt <= endDate }
            .prefix(limit)
            .map { $0 }
    }

    var stubbedGuides: [GuideRecord] = []

    func fetchGuides(familyId: String) async throws -> [GuideRecord] {
        fetchGuidesCallCount += 1
        return stubbedGuides
    }

    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String
    ) async throws {
        toggleCalled = true
        capturedToggleTodoId = todoId
        capturedActorMemberId = actorMemberId
    }
    var undoStatusCalled = false

    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws {
        undoStatusCalled = true
        capturedToggleTodoId = todoId
        capturedActorMemberId = actorMemberId
    }

    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        softDeleteCalled = true
        capturedLifecycleTodoId = todoId
        capturedActorMemberId = actorMemberId
    }

    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        archiveCalled = true
        capturedLifecycleTodoId = todoId
        capturedActorMemberId = actorMemberId
    }

    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        if let restoreTodoError {
            throw restoreTodoError
        }
        restoreCalled = true
        capturedLifecycleTodoId = todoId
        capturedActorMemberId = actorMemberId
    }

    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        undoDeleteCalled = true
        capturedLifecycleTodoId = todoId
        capturedActorMemberId = actorMemberId
    }

    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        permanentDeleteCalled = true
        capturedLifecycleTodoId = todoId
        capturedActorMemberId = actorMemberId
    }

    var unsubscribeGuideCalled = false
    var approveGuideUpgradeCalled = false
    var capturedApprovedGuideVersion: Int?

    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        unsubscribeGuideCalled = true
    }

    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        approveGuideUpgradeCalled = true
        capturedApprovedGuideVersion = toVersion
    }

    var batchUpdateCalled = false
    var capturedBatchUpdates: [(todoId: String, fields: [String: Any])] = []
    var chainShiftTransactionCalled = false
    var capturedChainShiftTargetTodoId: String?
    var capturedChainShiftAffectedTodoIds: [String] = []
    var capturedChainShiftOffset: DateComponents?
    var capturedExpectedUpdatedAtByTodoId: [String: Date] = [:]
    var chainShiftTransactionError: Error?
    var chainShiftTransactionResult: [Todo]?

    func batchUpdateTodos(
        familyId: String,
        updates: [(todoId: String, fields: [String: Any])],
        actorMemberId: String
    ) async throws {
        batchUpdateCalled = true
        capturedBatchUpdates = updates
        capturedActorMemberId = actorMemberId
    }

    func shiftTodosWithChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [Todo] {
        chainShiftTransactionCalled = true
        capturedFamilyId = familyId
        capturedChainShiftTargetTodoId = targetTodoId
        capturedChainShiftAffectedTodoIds = affectedTodoIds
        capturedChainShiftOffset = offset
        capturedExpectedUpdatedAtByTodoId = expectedUpdatedAtByTodoId
        capturedActorMemberId = actorMemberId
        if let chainShiftTransactionError {
            throw chainShiftTransactionError
        }
        guard let chainShiftTransactionResult else {
            throw MockTodoRepositoryError.missingChainShiftTransactionResult
        }
        return chainShiftTransactionResult
    }

    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle? {
        listenToTodosCallCount += 1
        // Return nil — mock does not provide real-time listening
        return nil
    }
    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void
    ) -> ListenerHandle? {
        listenToTodosCallCount += 1
        return nil
    }

    var stubbedMembers: [FamilyMemberInfo] = []

    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        fetchMembersCallCount += 1
        return stubbedMembers
    }

    var stubbedBriefingConfig: BriefingConfig = .systemDefault

    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig {
        stubbedBriefingConfig
    }

    var saveBriefingConfigCalled = false
    var capturedBriefingConfig: BriefingConfig?
    var capturedBriefingFamilyId: String?
    var saveBriefingConfigError: Error?

    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws {
        if let saveBriefingConfigError {
            throw saveBriefingConfigError
        }
        saveBriefingConfigCalled = true
        capturedBriefingConfig = config
        capturedBriefingFamilyId = familyId
    }

    var pendingSummary = TodoMutationPendingSummary(count: 0, earliestSequence: nil)
    var pendingSummaryError: Error?
    var clearedPendingFamilyId: String?
    var clearPendingError: Error?
    var eventEvidence: [String] = []

    func pendingMutationSummary(familyId: String) throws -> TodoMutationPendingSummary {
        if let pendingSummaryError { throw pendingSummaryError }
        return pendingSummary
    }

    func clearPendingMutations(familyId: String) throws {
        if let clearPendingError { throw clearPendingError }
        clearedPendingFamilyId = familyId
        eventEvidence.append("queue.cleanup.committed")
    }
    func enqueue(_ operation: TodoMutationOperation) throws {
        throw TodoRepositoryMutationError.storeUnavailable
    }

    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        nil
    }

    func nextReadyMutation(familyId: String, now: Date) throws -> TodoMutationOperation? {
        nil
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        throw TodoRepositoryMutationError.storeUnavailable
    }


    var createCustomTodosCalled = false
    var capturedCustomTodoTitle: String?
    var capturedCustomTodoGuideId: String?
    var capturedCustomTodoMemberIds: [String] = []
    var capturedCustomTodoSubjectKind: SubjectKind?
    var capturedCustomTodoWindowStart: String?
    var capturedCustomTodoWindowEnd: String?
    var capturedCustomTodoPrecision: Precision?
    var capturedCustomTodoDueAt: Date?

    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws {
        createCustomTodosCalled = true
        capturedCustomTodoTitle = request.title
        capturedCustomTodoGuideId = request.guideId
        capturedCustomTodoMemberIds = request.memberIds
        capturedCustomTodoSubjectKind = request.subjectKind
        capturedCustomTodoWindowStart = request.windowStart
        capturedCustomTodoWindowEnd = request.windowEnd
        capturedCustomTodoPrecision = request.precision
        capturedCustomTodoDueAt = request.dueAt
        capturedActorMemberId = request.actorMemberId
    }
}
private enum MockTodoRepositoryError: Error {
    case missingChainShiftTransactionResult
}
