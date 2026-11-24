import Testing
import Foundation
@testable import Parentodo

/// `makeGuideOperation` queues a Todo for 2026-06-01..07. SR-029 hides a queued item once its
/// window has ended, so a projection test runs on a day inside that week.
private let guideOperationDay = Date.fromISODateString("2026-06-03") ?? .distantPast

@Suite("FamilyDataStore projection")
struct FamilyDataStoreProjectionTests {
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
        let pureProjectionStore = FamilyDataStore(todoRepo: MockTodoRepository(), clock: { guideOperationDay })
        pureProjectionStore.currentUserId = "user-1"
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
            userRepo: MockUserRepository(),
            clock: { guideOperationDay }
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
            userRepo: MockUserRepository(),
            clock: { guideOperationDay }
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
            userRepo: MockUserRepository(),
            clock: { guideOperationDay }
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

    @Test("recompute handles all-archived todos")
    @MainActor func recomputeAllArchived() {
        let store = FamilyDataStore()
        store.todos = [
            makeShiftTodo(id: "t1", status: .archived),
            makeShiftTodo(id: "t2", status: .archived)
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

    @Test("memberStats returns empty when no todos")
    @MainActor func memberStatsEmpty() {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(id: "m1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: nil)
        ]
        store.todos = []
        #expect(store.memberStats().isEmpty)
    }

}
