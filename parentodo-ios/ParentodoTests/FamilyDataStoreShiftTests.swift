import Testing
import Foundation
@testable import Parentodo

// MARK: - FamilyDataStore Shift & Mutation Tests

@Suite("FamilyDataStore Shifts")
struct FamilyDataStoreShiftTests {

    private func makeTodo(
        id: String,
        guideId: String? = "g1",
        sortOrder: Int = 1,
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07",
        status: TodoStatus = .pending,
        dueAt: Date? = nil,
        memberId: String? = "m1",
        subscriptionId: String? = nil,
        previousStatus: TodoStatus? = nil
    ) -> Todo {
        Todo(
            id: id, guideId: guideId,
            subscriptionId: subscriptionId,
            title: "Todo \(id)",
            subjectKindOverride: memberId == nil ? .family : .member,
            subjectMemberIdOverride: memberId,
            scheduleRule: nil, sortOrder: sortOrder,
            windowStart: windowStart, windowEnd: windowEnd,
            precision: .week, dueAt: dueAt, memo: nil,
            status: status, completedAt: nil,
            taskType: nil, createdAt: nil,
            previousStatus: previousStatus
        )
    }

    private func makeGuideRecord(
        pendingUpgradeTo: Int? = nil,
        unsubscribedAt: Date? = nil
    ) -> GuideRecord {
        GuideRecord(
            id: "guide-doc-1",
            sourceGuideId: "guide-1",
            anchorType: .birthDate,
            guideVersion: 1,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: pendingUpgradeTo,
            subscriptions: [
                GuideSubscription(
                    id: "guide-doc-1:m1",
                    guideId: "guide-1",
                    subjectMemberId: "m1",
                    anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate),
                    guideVersion: 1,
                    startedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    unsubscribedAt: unsubscribedAt,
                    pendingUpgradeTo: pendingUpgradeTo
                )
            ]
        )
    }

    private func makeMember(
        id: String = "m1",
        role: MemberRole = .child,
        archivedAt: Date? = nil,
        userId: String? = nil
    ) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: "Member \(id)",
            role: role.rawValue,
            gender: "Boy",
            isBorn: true,
            birthDate: Date(timeIntervalSince1970: 1_700_000_000),
            archivedAt: archivedAt,
            userId: userId
        )
    }

    @MainActor
    private func configureActor(_ store: FamilyDataStore) {
        store.currentUserId = "user-1"
        store.members = [makeMember(id: "parent-1", role: .parent, userId: "user-1")]
    }
    private func makeGuide() -> Guide {
        Guide(
            id: "guide-1",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Projection fixture",
            icon: "calendar",
            items: [
                GuideItem(
                    id: "item-1",
                    title: "Guide Todo",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 1),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 1,
                    taskType: nil
                )
            ]
        )
    }

    private func makeGuideOperation(
        id: String = "operation-guide-1",
        state: TodoMutationState = .queued,
        errorCode: TodoMutationErrorCode? = nil
    ) -> TodoMutationOperation {
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
        let subscriptionID = "guide-1__m1"
        let todo = TodoGuideTodoCreate(
            id: "\(subscriptionID)__item-1",
            title: "Guide Todo",
            guideId: "guide-1",
            sourceGuideId: "guide-1",
            sourceGuideItemId: "item-1",
            subscriptionId: subscriptionID,
            guideVersion: 1,
            subjectMemberId: "m1",
            anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate),
            scheduleRule: makeGuide().items[0].scheduleRule,
            sortOrder: 1,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-07",
            precision: .week,
            taskType: nil
        )
        let payload = TodoGuideCreatePayload(
            guideId: "guide-1",
            guideVersion: 1,
            subjectMemberId: "m1",
            anchorDate: anchorDate,
            anchorKind: .birthDate,
            subscriptionId: subscriptionID,
            activityId: "\(subscriptionID)__subscribed",
            todoCreates: [todo]
        )
        let operation = TodoMutationOperation.guideCreate(
            id: id,
            familyId: "test-fam",
            actorUID: "user-1",
            actorMemberId: "parent-1",
            payload: payload,
            createdAt: anchorDate
        )
        return operation.withServerState(
            state: state,
            attemptCount: state == .queued ? 0 : 1,
            lastErrorCode: errorCode,
            updatedAt: anchorDate.addingTimeInterval(1)
        )
    }

    @Test("family context replacement installs fresh listeners and discards previous state")
    @MainActor
    func familyContextReplacementReplacesListenersAndState() async throws {
        let repository = MockTodoRepository()
        repository.stubbedMembers = [makeMember(id: "member-a")]
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )

        try await store.prepareFamilyContext(familyId: "family-a", uid: "user-a")
        repository.stubbedMembers = [makeMember(id: "member-b")]
        try await store.prepareFamilyContext(familyId: "family-b", uid: "user-b")

        #expect(store.familyId == "family-b")
        #expect(store.currentUserId == "user-b")
        #expect(store.members.map(\.id) == ["member-b"])
        #expect(repository.listenToTodosCallCount == 2)
        #expect(repository.listenToOperationsCallCount == 2)
    }

    // MARK: - Firestore operation acceptance

    @Test("REQ-006 Guide creation validation rejects a missing member before persistence")
    func req006GuideCreationValidationRejectsMissingMember() {
        #expect(throws: NSError.self) {
            try TodoCreateMutationValidator.validateGuideCreate(
                familyId: "test-fam",
                guide: makeGuide(),
                memberId: ""
            )
        }
    }

    @Test("REQ-008 REQ-009 projection reconciliation preserves one Todo in either listener order")
    @MainActor func req008Req009ProjectionReconcilesInEitherListenerOrder() async throws {
        let queued = makeGuideOperation()
        let authoritative = try #require(queued.guideCreatePayload?.todos.first)
        let pureProjectionStore = FamilyDataStore(todoRepo: MockTodoRepository())
        #expect(
            pureProjectionStore.mergedTodos(
                authoritativeTodos: [],
                operations: [queued]
            ).map(\.id) == [authoritative.id]
        )

        let operationsFirstRepository = MockTodoRepository()
        let operationsFirstStore = FamilyDataStore(
            todoRepo: operationsFirstRepository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        try await operationsFirstStore.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        operationsFirstRepository.emitOperations([queued])
        #expect(operationsFirstStore.todos.map(\.id) == [authoritative.id])
        operationsFirstRepository.emitTodos([authoritative])
        #expect(operationsFirstStore.todos.map(\.id) == [authoritative.id])

        let authoritativeFirstRepository = MockTodoRepository()
        let authoritativeFirstStore = FamilyDataStore(
            todoRepo: authoritativeFirstRepository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        try await authoritativeFirstStore.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        authoritativeFirstRepository.emitTodos([authoritative])
        #expect(authoritativeFirstStore.todos.map(\.id) == [authoritative.id])
        authoritativeFirstRepository.emitOperations([queued])
        #expect(authoritativeFirstStore.todos.map(\.id) == [authoritative.id])
    }

    @Test("REQ-010 REQ-011 REQ-013 rejected operation rolls back projection and reports one alert")
    @MainActor func req010Req011Req013RejectedOperationRollsBackProjection() async throws {
        let repository = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        let queued = makeGuideOperation()
        let rejected = makeGuideOperation(state: .rejected, errorCode: .stale)

        try await store.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        repository.emitOperations([queued])
        #expect(store.todos.count == 1)

        repository.emitOperations([rejected])
        let terminalAlert = store.lastError
        #expect(store.todos.isEmpty)
        #expect(terminalAlert == "The Guide was not added because the family data changed.")

        repository.emitOperations([rejected])
        repository.emitTodos([], event: .recovered(projection: .todos))
        #expect(store.lastError == terminalAlert)
    }

    // MARK: - Operation failure projection and messaging

    @Test("operation failure mapping keeps retryable codes queued and rejects terminal codes")
    func operationFailureMappingKeepsRetryableCodesQueuedAndRejectsTerminalCodes() {
        let retryable: [TodoMutationErrorCode] = [.network, .server]
        let terminal: [TodoMutationErrorCode] = [
            .stale, .schema, .unauthenticated, .invalidRequest,
            .permissionDenied, .notFound
        ]

        for code in retryable {
            #expect(code.isRetryable)
            #expect(TodoMutationTerminalMapper.map(code) == .remainQueued(code))
        }
        for code in terminal {
            #expect(!code.isRetryable)
            #expect(TodoMutationTerminalMapper.map(code) == .reject(code))
        }
    }

    @Test("operation failure state preserves retry and terminal metadata")
    func operationFailureStatePreservesRetryAndTerminalMetadata() {
        let queued = makeGuideOperation()
        let retryUpdatedAt = Date(timeIntervalSince1970: 1_704_067_210)
        let retrying = queued.withServerState(
            state: .queued,
            attemptCount: 3,
            lastErrorCode: .network,
            updatedAt: retryUpdatedAt
        )
        let rejectedUpdatedAt = Date(timeIntervalSince1970: 1_704_067_220)
        let rejected = retrying.withServerState(
            state: .rejected,
            attemptCount: retrying.attemptCount,
            lastErrorCode: .stale,
            updatedAt: rejectedUpdatedAt
        )

        #expect(retrying.state == .queued)
        #expect(retrying.attemptCount == 3)
        #expect(retrying.lastErrorCode == .network)
        #expect(retrying.updatedAt == retryUpdatedAt)
        #expect(retrying.isValidForPersistence)

        #expect(rejected.state == .rejected)
        #expect(rejected.attemptCount == 3)
        #expect(rejected.lastErrorCode == .stale)
        #expect(rejected.updatedAt == rejectedUpdatedAt)
        #expect(rejected.createdAt == queued.createdAt)
        #expect(rejected.payload == queued.payload)
        #expect(rejected.isValidForPersistence)
    }

    @Test("Firebase NSError failures remain retryable operation mappings")
    @MainActor func firebaseNSErrorFailuresRemainRetryableOperationMappings() async {
        let client = TodoLifecycleAPIClientRepository(
            session: .shared,
            bearerTokenProvider: {
                throw NSError(
                    domain: "FIRFirestoreErrorDomain",
                    code: 14,
                    userInfo: [NSLocalizedDescriptionKey: "The service is unavailable."]
                )
            },
            baseURL: URL(string: "https://example.invalid")!,
            databaseID: "test-database"
        )

        do {
            _ = try await client.call("transitionTodoStatus", [:])
            Issue.record("Expected Firebase NSError to be mapped to a lifecycle error")
        } catch let error as TodoLifecycleAPIError {
            guard case .network = error else {
                Issue.record("Expected Firebase NSError to map to a retryable network error")
                return
            }
            #expect(TodoMutationTerminalMapper.map(.network) == .remainQueued(.network))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("retryable failures retain projection while terminal failures roll it back")
    @MainActor func retryableFailureRetainsProjectionWhileTerminalFailureRollsItBack() async throws {
        let repository = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        let queued = makeGuideOperation(id: "operation-retry")
        let retrying = queued.withServerState(
            state: .queued,
            attemptCount: 2,
            lastErrorCode: .server,
            updatedAt: Date(timeIntervalSince1970: 1_704_067_210)
        )
        let rejected = retrying.withServerState(
            state: .rejected,
            attemptCount: retrying.attemptCount,
            lastErrorCode: .stale,
            updatedAt: Date(timeIntervalSince1970: 1_704_067_220)
        )
        let projectedTodo = try #require(queued.guideCreatePayload?.todos.first)

        try await store.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        repository.emitOperations([retrying])
        #expect(store.todos.map(\.id) == [projectedTodo.id])
        #expect(store.lastError == nil)

        repository.emitOperations([rejected])
        #expect(store.todos.isEmpty)
        #expect(store.lastError == "The Guide was not added because the family data changed.")
    }

    @Test("terminal operation alerts map each code and deduplicate repeated rollbacks")
    @MainActor func terminalOperationAlertsMapEachCodeAndDeduplicateRepeatedRollbacks() async throws {
        let repository = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        let terminalCases: [(TodoMutationErrorCode, String)] = [
            (.stale, "The Guide was not added because the family data changed."),
            (.invalidRequest, "The Guide could not be added."),
            (.schema, "The Guide could not be added."),
            (.permissionDenied, "The Guide was not added because permission was denied."),
            (.notFound, "The Guide could not be added because its data is no longer available."),
            (.unauthenticated, "The Guide was not added because you are signed out.")
        ]
        var firstRejected: TodoMutationOperation?
        var lastMessage = ""

        try await store.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        for (index, terminalCase) in terminalCases.enumerated() {
            let queued = makeGuideOperation(id: "operation-terminal-\(index)")
            let rejected = queued.withServerState(
                state: .rejected,
                attemptCount: index + 1,
                lastErrorCode: terminalCase.0,
                updatedAt: Date(timeIntervalSince1970: 1_704_067_200 + Double(index))
            )

            repository.emitOperations([queued])
            #expect(store.todos.count == 1)

            repository.emitOperations([rejected])
            #expect(store.todos.isEmpty)
            #expect(store.lastError == terminalCase.1)

            if index == 0 { firstRejected = rejected }
            lastMessage = terminalCase.1
        }

        let first = try #require(firstRejected)
        repository.emitOperations([first])
        #expect(store.lastError == lastMessage)
    }

    // MARK: - toggleTodo

    @Test("toggleTodo persists the supplied occurrence and clears it on undo")
    @MainActor func toggleTodoOptimistic() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeTodo(id: "t1", status: .pending)]

        store.toggleTodo("t1", occurredOn: "2026-08-05")
        await Task.yield()

        #expect(store.todos[0].status == .done)
        #expect(store.todos[0].completedAt != nil)
        #expect(store.todos[0].completedBy == "parent-1")
        #expect(store.todos[0].occurredOn == "2026-08-05")
        #expect(repo.capturedOccurredOn == "2026-08-05")

        store.toggleTodo("t1")
        await Task.yield()

        #expect(store.todos[0].status == .pending)
        #expect(store.todos[0].completedAt == nil)
        #expect(store.todos[0].completedBy == nil)
        #expect(store.todos[0].occurredOn == nil)
        #expect(repo.capturedOccurredOn == nil)
        store.toggleTodo("t1", occurredOn: nil)
        #expect(store.todos[0].status == .done)
        #expect(store.todos[0].occurredOn == nil)
    }

    @Test("toggleTodo rejects archived status before repository write")
    @MainActor func toggleTodoRejectsArchivedBeforeRepositoryWrite() {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeTodo(id: "t1", status: .archived)]

        store.toggleTodo("t1")

        #expect(store.todos[0].status == .archived)
        #expect(store.lastError == "Choose a pending or completed Todo before saving this status change.")
        #expect(repo.toggleCalled == false)
    }

    @Test("toggleTodo does nothing for unknown id")
    @MainActor func toggleTodoUnknownId() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeTodo(id: "t1")]

        store.toggleTodo("nonexistent")
        #expect(store.todos[0].status == .pending)
    }

    @Test("toggleTodo does nothing without familyId")
    @MainActor func toggleTodoNoFamilyId() {
        let store = FamilyDataStore()
        store.todos = [makeTodo(id: "t1")]

        store.toggleTodo("t1")
        #expect(store.todos[0].status == .pending)
    }

    // MARK: - softDeleteTodo

    @Test("softDeleteTodo archives optimistically")
    @MainActor func softDeleteOptimistic() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeTodo(id: "t1")]

        store.softDeleteTodo("t1")
        #expect(store.todos[0].status == .archived)
    }

    @Test("softDeleteTodo does nothing for unknown id")
    @MainActor func softDeleteUnknownId() {
        let store = FamilyDataStore()
        store.familyId = "test-fam"
        store.todos = [makeTodo(id: "t1")]

        store.softDeleteTodo("nonexistent")
        #expect(store.todos[0].status == .pending)
    }

    @Test("softDeleteTodo does nothing without familyId")
    @MainActor func softDeleteNoFamilyId() {
        let store = FamilyDataStore()
        store.todos = [makeTodo(id: "t1")]

        store.softDeleteTodo("t1")
        #expect(store.todos[0].status == .pending)
    }

    // MARK: - FamilyMemberInfo computed properties

    @Test("FamilyMemberInfo avatarStyle returns correct styles")
    @MainActor func avatarStyles() {
        let mama = FamilyMemberInfo(id: "p1", name: "Mom", role: "parent", gender: "female", isBorn: true, birthDate: nil)
        #expect(mama.avatarStyle == .mama)

        let papa = FamilyMemberInfo(id: "p2", name: "Dad", role: "parent", gender: "male", isBorn: true, birthDate: nil)
        #expect(papa.avatarStyle == .papa)

        let boy = FamilyMemberInfo(id: "c1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: Date())
        #expect(boy.avatarStyle == .toddlerBoy)

        let girl = FamilyMemberInfo(id: "c2", name: "Aki", role: "child", gender: "Girl", isBorn: true, birthDate: Date())
        #expect(girl.avatarStyle == .toddlerGirl)

        let baby = FamilyMemberInfo(id: "c3", name: "Baby", role: "child", gender: "Unknown", isBorn: false, birthDate: nil)
        #expect(baby.avatarStyle == .baby)
    }

    // MARK: - Recompute edge cases

    @Test("recompute handles all-archived todos")
    @MainActor func recomputeAllArchived() {
        let store = FamilyDataStore()
        store.todos = [
            makeTodo(id: "t1", status: .archived),
            makeTodo(id: "t2", status: .archived)
        ]
        #expect(store.totalCount == 0)
        #expect(store.completedCount == 0)
        #expect(store.deletedCount == 2)
        #expect(store.completionPercentage == 0)
    }

    @Test("recompute handles empty todos")
    @MainActor func recomputeEmpty() {
        let store = FamilyDataStore()
        store.todos = []
        #expect(store.totalCount == 0)
        #expect(store.completionPercentage == 0)
        #expect(store.completionRatio == 0)
    }

    @Test("todosFor returns empty for unpopulated category")
    @MainActor func todosForEmpty() {
        let store = FamilyDataStore()
        store.todos = []
        #expect(store.todosFor(.today).isEmpty)
        #expect(store.todosFor(.future).isEmpty)
        #expect(store.rescheduleItems.isEmpty)
    }

    // MARK: - memberStats edge cases

    @Test("memberStats returns empty when no todos")
    @MainActor func memberStatsEmpty() {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(id: "m1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: nil)
        ]
        store.todos = []
        #expect(store.memberStats().isEmpty)
    }

    @Test("memberStats falls back to generic member label for unknown member subject")
    @MainActor func memberStatsUnknownMember() {
        let store = FamilyDataStore()
        store.members = []
        store.todos = [makeTodo(id: "t1")]
        let stats = store.memberStats()
        #expect(stats.count == 1)
        #expect(stats.first?.name == "Member")
    }

    // MARK: - Lifecycle actions

    @Test("unsubscribeGuide archives active todos and clears pending upgrade locally")
    @MainActor func unsubscribeGuideArchivesActiveTodos() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        store.activeGuides = [makeGuideRecord(pendingUpgradeTo: 2)]
        store.todos = [
            makeTodo(id: "active", guideId: "guide-doc-1", status: .pending, subscriptionId: "guide-doc-1:m1"),
            makeTodo(id: "done", guideId: "guide-doc-1", status: .done, subscriptionId: "guide-doc-1:m1"),
            makeTodo(id: "other", guideId: "other-guide", status: .pending)
        ]

        try await store.unsubscribeGuide(store.activeGuides[0])

        #expect(repo.unsubscribeGuideCalled)
        #expect(store.activeGuides[0].unsubscribedAt != nil)
        #expect(store.activeGuides[0].pendingUpgradeTo == nil)
        #expect(store.todos.first { $0.id == "active" }?.status == .pending)
        #expect(store.todos.first { $0.id == "done" }?.status == .done)
        #expect(store.todos.first { $0.id == "other" }?.status == .pending)
    }

    @Test("approveGuideUpgrade updates guide version and clears pending upgrade")
    @MainActor func approveGuideUpgradeClearsPendingUpgrade() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        store.activeGuides = [makeGuideRecord(pendingUpgradeTo: 3)]

        try await store.approveGuideUpgrade(store.activeGuides[0])

        #expect(repo.approveGuideUpgradeCalled)
        #expect(repo.capturedApprovedGuideVersion == 3)
        #expect(store.activeGuides[0].guideVersion == 3)
        #expect(store.activeGuides[0].pendingUpgradeTo == nil)
    }

    @Test("archiveMember archives active member todos and preserves terminal history")
    @MainActor func archiveMemberArchivesActiveTodos() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(todoRepo: todoRepo, familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.members = [
            makeMember(),
            makeMember(id: "parent-1", role: .parent, userId: "user-1")
        ]
        store.todos = [
            makeTodo(id: "active", status: .pending, memberId: "m1"),
            makeTodo(id: "done", status: .done, memberId: "m1"),
            makeTodo(id: "other", status: .pending, memberId: "m2")
        ]

        try await store.archiveMember(memberId: "m1", by: "user-1", reason: "memberArchived")

        #expect(familyRepo.archiveMemberCalled)
        #expect(familyRepo.capturedArchivedMemberId == "m1")
        #expect(familyRepo.capturedArchivedByUserId == "user-1")
        #expect(todoRepo.batchUpdateCalled == false)
        #expect(store.members[0].isArchived)
        #expect(store.members[0].archivedBy == "user-1")
        #expect(store.todos.first { $0.id == "active" }?.status == .archived)
        #expect(store.todos.first { $0.id == "active" }?.previousStatus == .pending)
        #expect(store.todos.first { $0.id == "done" }?.status == .done)
        #expect(store.todos.first { $0.id == "other" }?.status == .pending)
    }

    @Test("restoreMember delegates one server operation without sequential Todo restores")
    @MainActor func restoreMemberDelegatesOneServerOperation() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(todoRepo: todoRepo, familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.currentUserId = "user-1"
        store.members = [
            makeMember(archivedAt: Date()),
            makeMember(id: "parent-1", role: .parent, userId: "user-1")
        ]
        store.todos = [
            makeTodo(
                id: "archived",
                status: .archived,
                memberId: "m1",
                previousStatus: .skipped
            ),
            makeTodo(id: "done", status: .done, memberId: "m1")
        ]

        try await store.restoreMember(memberId: "m1", restoreTodos: true)

        #expect(familyRepo.restoreMemberCalled)
        #expect(familyRepo.capturedRestoredMemberId == "m1")
        #expect(!todoRepo.restoreCalled)
        #expect(store.members[0].isArchived == false)
        #expect(store.todos.first { $0.id == "archived" }?.status == .archived)
        #expect(store.todos.first { $0.id == "archived" }?.previousStatus == .skipped)
    }

    @Test("departParent archives self parent through repository")
    @MainActor func departParentArchivesSelfParent() async throws {
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.members = [
            makeMember(id: "parent-1", role: .parent, userId: "user-1")
        ]

        try await store.departParent(memberId: "parent-1", userId: "user-1")

        #expect(familyRepo.departParentCalled)
        #expect(familyRepo.capturedDepartedMemberId == "parent-1")
        #expect(familyRepo.capturedDepartedUserId == "user-1")
        #expect(store.members[0].isArchived)
    }
}
