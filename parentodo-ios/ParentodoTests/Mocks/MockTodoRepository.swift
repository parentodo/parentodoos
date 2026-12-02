import Foundation
@testable import Parentodo

@MainActor
final class MockTodoRepository: TodoRepositoryProtocol {
    var createTodosCalled = false
    var capturedFamilyId: String?
    var capturedGuideId: String?
    var capturedMemberId: String?

    var stubbedTodos: [Todo] = []
    var stubbedOperations: [TodoMutationOperation] = []
    var queueGuideCreateCalled = false
    var loadOperationsCallCount = 0
    var listenToOperationsCallCount = 0
    var drainOperationsCallCount = 0
    private var operationsOnChange: (@MainActor ([TodoMutationOperation]) -> Void)?
    private var todosOnChange: (@MainActor ([Todo]) -> Void)?
    private var todosOnListenerEvent: (@MainActor (TodoListenerEvent) -> Void)?
    var fetchTodosCallCount = 0
    var fetchMembersCallCount = 0
    var fetchGuidesCallCount = 0
    var listenToTodosCallCount = 0
    var toggleCalled = false
    var toggleStatusHandler: (@MainActor () async throws -> Void)?
    var softDeleteCalled = false
    var archiveCalled = false
    var restoreCalled = false
    var restoreTodoError: Error?
    var undoDeleteCalled = false
    var permanentDeleteCalled = false
    var permanentDeleteHandler: (@MainActor () async throws -> Void)?
    var capturedToggleTodoId: String?
    var capturedLifecycleTodoId: String?
    var capturedActorMemberId: String?
    var capturedGuide: Guide?
    var capturedOccurredOn: String?
    var capturedGuideMemberPairs: [(guideId: String, memberId: String)] = []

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
        capturedGuide = guide
        capturedMemberId = memberId
        capturedActorMemberId = actorMemberId
        capturedGuideMemberPairs.append((guide.id, memberId))
    }
    func queueGuideCreate(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws -> TodoGuideCreateProjection {
        createTodosCalled = true
        queueGuideCreateCalled = true
        capturedFamilyId = familyId
        capturedGuideId = guide.id
        capturedMemberId = memberId
        capturedActorMemberId = actorMemberId

        let payload = try TodoRepository.guideCreatePayload(
            guide: guide,
            memberId: memberId,
            anchorDate: anchorDate
        )
        let operation = TodoMutationOperation.guideCreate(
            familyId: familyId,
            actorUID: "mock-actor-uid",
            actorMemberId: actorMemberId,
            payload: payload
        )
        stubbedOperations.append(operation)
        operationsOnChange?(stubbedOperations)
        return TodoGuideCreateProjection(operation: operation, guideCreate: payload)
    }

    func loadOperations(familyId: String) async throws -> [TodoMutationOperation] {
        loadOperationsCallCount += 1
        return stubbedOperations.filter { $0.familyId == familyId }
    }

    func listenToOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? {
        listenToOperationsCallCount += 1
        operationsOnChange = onChange
        return MockTodoListenerHandle()
    }

    func drainOperations(familyId: String) async {
        drainOperationsCallCount += 1
    }

    func emitOperations(_ operations: [TodoMutationOperation]) {
        stubbedOperations = operations
        operationsOnChange?(operations)
    }

    func emitTodos(
        _ todos: [Todo],
        event: TodoListenerEvent? = nil
    ) {
        stubbedTodos = todos
        todosOnChange?(todos)
        if let event {
            todosOnListenerEvent?(event)
        }
    }

    func fetchTodos(familyId: String) async throws -> [Todo] {
        fetchTodosCallCount += 1
        return stubbedTodos
    }

    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo] {
        FamilyDataStore.overduePendingTodos(from: stubbedTodos, today: today)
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
        actorMemberId: String,
        occurredOn: String?
    ) async throws {
        toggleCalled = true
        capturedToggleTodoId = todoId
        capturedActorMemberId = actorMemberId
        capturedOccurredOn = occurredOn
        try await toggleStatusHandler?()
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
        try await permanentDeleteHandler?()
    }

    var capturedTodoDetails: (
        title: String,
        memo: String?,
        window: TodoDetailsWindow?,
        subject: TodoDetailsSubject?
    )?
    var updateTodoDetailsHandler: (@MainActor () async throws -> Void)?

    func updateCustomTodoDetails(
        familyId: String, todoId: String, title: String, memo: String?,
        actorMemberId: String
    ) async throws {
        capturedTodoDetails = (title, memo, nil, nil)
        try await updateTodoDetailsHandler?()
    }

    func updateCustomTodoDetails(_ edit: TodoDetailsEdit) async throws {
        capturedTodoDetails = (edit.title, edit.memo, edit.window, edit.subject)
        try await updateTodoDetailsHandler?()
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
    var capturedChainShiftMode: TodoShiftMode?
    var capturedExpectedUpdatedAtByTodoId: [String: Date] = [:]
    var chainShiftTransactionError: Error?
    var chainShiftHandler: (@MainActor () async throws -> [Todo])?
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
        payload: TodoScheduleShiftPayload
    ) async throws -> [Todo] {
        chainShiftTransactionCalled = true
        capturedFamilyId = familyId
        capturedChainShiftTargetTodoId = payload.targetTodoId
        capturedChainShiftAffectedTodoIds = payload.affectedTodoIds
        capturedChainShiftOffset = payload.offset
        capturedChainShiftMode = payload.mode
        capturedExpectedUpdatedAtByTodoId = payload.expectedUpdatedAtByTodoId
        capturedActorMemberId = payload.actorMemberId
        if let chainShiftHandler { return try await chainShiftHandler() }
        if let chainShiftTransactionError {
            throw chainShiftTransactionError
        }
        guard let chainShiftTransactionResult else {
            throw MockTodoRepositoryError.missingChainShiftTransactionResult
        }
        return chainShiftTransactionResult
    }

    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void
    ) -> ListenerHandle? {
        listenToTodosCallCount += 1
        todosOnChange = onChange
        return MockTodoListenerHandle()
    }

    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void
    ) -> ListenerHandle? {
        listenToTodosCallCount += 1
        todosOnChange = onChange
        todosOnListenerEvent = onListenerEvent
        return MockTodoListenerHandle()
    }

    /// The server's Members. `cachedMembers`, when set, is what a read that may fall back to the cache returns.
    var stubbedMembers: [FamilyMemberInfo] = []
    var cachedMembers: [FamilyMemberInfo]?
    var fetchMembersError: Error?
    var onFetchMembers: (() -> Void)?

    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        fetchMembersCallCount += 1
        onFetchMembers?()
        if let fetchMembersError { throw fetchMembersError }
        return cachedMembers ?? stubbedMembers
    }

    func fetchMembersFromServer(familyId: String) async throws -> [FamilyMemberInfo] {
        fetchMembersCallCount += 1
        onFetchMembers?()
        if let fetchMembersError { throw fetchMembersError }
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

    var createCustomTodosCalled = false
    var capturedCustomTodoTitle: String?
    var capturedCustomTodoGuideId: String?
    var capturedCustomTodoMemberIds: [String] = []
    var capturedCustomTodoSubjectKind: SubjectKind?
    var capturedCustomTodoWindowStart: String?
    var capturedCustomTodoWindowEnd: String?
    var capturedCustomTodoPrecision: Precision?
    var capturedCustomTodoDueAt: Date?
    var capturedCustomTodoSelection: TodoDateSelection?
    var capturedCustomTodoToday: String?
    var capturedCustomTodoFirstWeekday: Int?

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
        capturedCustomTodoSelection = request.selection
        capturedCustomTodoToday = request.today
        capturedCustomTodoFirstWeekday = request.firstWeekday
        capturedActorMemberId = request.actorMemberId
    }
}
private final class MockTodoListenerHandle: ListenerHandle {
    private(set) var isCancelled = false

    func cancel() {
        isCancelled = true
    }
}
private enum MockTodoRepositoryError: Error {
    case missingChainShiftTransactionResult
}
