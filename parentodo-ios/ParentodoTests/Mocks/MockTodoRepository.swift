import Foundation
@testable import Parentodo

@MainActor
final class MockTodoRepository: TodoRepositoryProtocol {
    var createTodosCalled = false
    var capturedFamilyId: String?
    var capturedGuideId: String?
    var capturedMemberId: String?
    var capturedAnchorDate: Date?

    var stubbedTodos: [Todo] = []
    var stubbedActivities: [TodoActivity] = []
    var toggleCalled = false
    var softDeleteCalled = false
    var archiveCalled = false
    var restoreCalled = false
    var undoDeleteCalled = false
    var permanentDeleteCalled = false
    var capturedToggleTodoId: String?
    var capturedLifecycleTodoId: String?
    var capturedActorMemberId: String?

    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) async throws {
        createTodosCalled = true
        capturedFamilyId = familyId
        capturedGuideId = guide.id
        capturedMemberId = memberId
        capturedAnchorDate = anchorDate
    }

    func fetchTodos(familyId: String) async throws -> [Todo] {
        stubbedTodos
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
        stubbedGuides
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

    func shiftTodosWithChainTransaction(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        today: String,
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
        return chainShiftTransactionResult ?? stubbedTodos.filter { affectedTodoIds.contains($0.id) }
    }

    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle? {
        // Return nil — mock does not provide real-time listening
        return nil
    }

    var stubbedMembers: [FamilyMemberInfo] = []

    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        stubbedMembers
    }

    var stubbedBriefingConfig: BriefingConfig = .systemDefault

    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig {
        stubbedBriefingConfig
    }

    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws {
        // stub
    }

    var capturedTaskTypeUpdates: [(todoId: String, taskType: TaskType)] = []

    func updateTaskTypes(
        familyId: String,
        updates: [(todoId: String, taskType: TaskType)],
        actorMemberId: String
    ) async throws {
        capturedTaskTypeUpdates = updates
        capturedActorMemberId = actorMemberId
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
    ) async throws {
        createCustomTodosCalled = true
        capturedCustomTodoTitle = title
        capturedCustomTodoGuideId = guideId
        capturedCustomTodoMemberIds = memberIds
        capturedCustomTodoSubjectKind = subjectKind
        capturedCustomTodoWindowStart = windowStart
        capturedCustomTodoWindowEnd = windowEnd
        capturedCustomTodoPrecision = precision
        capturedCustomTodoDueAt = dueAt
        capturedActorMemberId = actorMemberId
    }
}
