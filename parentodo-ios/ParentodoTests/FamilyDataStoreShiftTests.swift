import Testing
import Foundation
@testable import Parentodo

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

    // MARK: - toggleTodo

    // MARK: - softDeleteTodo

    // MARK: - FamilyMemberInfo computed properties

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

    // MARK: - Lifecycle actions

}
