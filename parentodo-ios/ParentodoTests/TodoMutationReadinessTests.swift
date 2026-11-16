import Foundation
import Testing
@testable import Parentodo

@Suite("Todo mutation readiness", .serialized) @MainActor
struct TodoMutationReadinessTests {
    @Test("queued and acknowledged Guide projections stay saving until authoritative revisions arrive")
    func projectionsRequireCommittedRevisions() {
        let (store, _) = makeStore()
        let operation = store.mutationOperations[0]
        let id = operation.guideCreatePayload?.todoCreates.first?.id ?? ""
        #expect(store.mutationReadiness(for: id) == .saving)
        #expect(store.mutationReadiness(for: id).isSaving)
        #expect(!store.mutationReadiness(for: id).isReady)

        store.mutationOperations = [operation.withServerState(
            state: .acknowledged, attemptCount: 1, lastErrorCode: nil, updatedAt: Date()
        )]
        #expect(store.mutationReadiness(for: id) == .saving)
        store.authoritativeTodos = store.todos
        #expect(store.mutationReadiness(for: id) == .saving)

        store.authoritativeTodos = store.todos.map(committedTodo)
        store.todos = store.authoritativeTodos
        #expect(store.mutationReadiness(for: id) == .ready)
    }

    @Test("pending Guide completion and lifecycle actions do not mutate or call the repository")
    func pendingActionsAreBlocked() {
        let (store, repo) = makeStore()
        let operation = store.mutationOperations[0]
        let id = operation.guideCreatePayload?.todoCreates.first?.id ?? ""
        let previous = store.todos

        #expect(store.toggleTodo(id) == nil)
        store.archiveTodo(id)
        store.softDeleteTodo(id)
        store.restoreTodo(id)
        store.undoDeleteTodo(id)
        store.permanentlyDeleteTodo(id)

        #expect(store.todos == previous)
        #expect(!repo.toggleCalled)
        #expect(!repo.archiveCalled)
        #expect(!repo.softDeleteCalled)
        #expect(!repo.restoreCalled)
        #expect(!repo.undoDeleteCalled)
        #expect(!repo.permanentDeleteCalled)
        #expect(store.lastError == "This Todo is still saving. Please wait until it has been saved.")
    }

    @Test("all schedule shift entry points leave saving Todos unchanged")
    func pendingShiftsAreBlocked() async {
        let (store, repo) = makeStore()
        let operation = store.mutationOperations[0]
        let id = operation.guideCreatePayload?.todoCreates.first?.id ?? ""
        let previous = store.todos

        await store.applyShiftWithChain(todoId: id, deltaDays: 1)
        await store.applyShiftSolo(todoId: id, offset: DateComponents(day: 1))
        await store.applyCustomShift(todoId: id, newStartDate: "2026-06-02")

        #expect(store.todos == previous)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.lastError == "This Todo is still saving. Please wait until it has been saved.")
    }

    @Test("a ready target cannot chain-shift a still-saving sibling")
    func chainChecksEveryAffectedTodo() async {
        let (store, repo) = makeStore()
        guard let first = store.todos.first else {
            Issue.record("Expected a projected Guide Todo")
            return
        }
        let committed = committedTodo(first)
        store.authoritativeTodos = [committed]
        store.todos[0] = committed
        let previous = store.todos
        #expect(store.mutationReadiness(for: committed.id).isReady)

        await store.applyShiftWithChain(todoId: committed.id, deltaDays: 1)

        #expect(store.todos == previous)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.lastError == "This Todo is still saving. Please wait until it has been saved.")
    }

    @Test("completion becomes available after authoritative save")
    func committedTodoCanBeCompleted() async throws {
        let (store, repo) = makeStore()
        store.authoritativeTodos = store.todos.map(committedTodo)
        store.todos = store.authoritativeTodos
        let id = try #require(store.todos.first?.id)

        let task = try #require(store.toggleTodo(id))
        await task.value

        #expect(repo.toggleCalled)
        #expect(store.todos.first?.status == .done)
    }

    @Test("missing rows are unavailable and legacy loaded rows are not mistaken for pending creates")
    func readinessUsesOperationProvenance() {
        let (store, _) = makeStore()
        #expect(store.mutationReadiness(for: "missing") == .unavailable)
        let loaded = store.todos
        store.mutationOperations = []
        store.authoritativeTodos = loaded
        #expect(store.mutationReadiness(for: loaded[0].id) == .ready)
        store.familyId = nil
        #expect(store.mutationReadiness(for: loaded[0].id) == .unavailable)
    }

    private func makeStore() -> (FamilyDataStore, MockTodoRepository) {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1", name: "Parent", role: "parent", gender: "female",
                isBorn: true, birthDate: nil, userId: "user-1"
            ),
            // Guide Todos are anchored to a member; without it the shift is refused
            // before the readiness check this suite covers.
            FamilyMemberInfo(
                id: "child-1", name: "Child", role: MemberRole.child.rawValue, gender: "Boy",
                isBorn: true, birthDate: Date.fromISODateString("2026-01-15"), birthCivilDate: "2026-01-15"
            )
        ]
        let creates = (1...2).map { index in
            TodoGuideTodoCreate(
                id: "guide-1__child-1__item-\(index)", title: "Guide Todo \(index)",
                guideId: "guide-1", sourceGuideId: "guide-1", sourceGuideItemId: "item-\(index)",
                subscriptionId: "guide-1__child-1", guideVersion: 1, subjectMemberId: "child-1",
                anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
                scheduleRule: ScheduleRule(distance: DateComponents(day: index)), sortOrder: index,
                windowStart: "2026-06-01", windowEnd: "2026-06-02", precision: .day, taskType: nil
            )
        }
        let payload = TodoGuideCreatePayload(
            guideId: "guide-1", guideVersion: 1, subjectMemberId: "child-1", anchorDate: Date(),
            anchorKind: .birthDate, subscriptionId: "guide-1__child-1",
            activityId: "guide-1__child-1__subscribed", todoCreates: creates
        )
        let operation = TodoMutationOperation.guideCreate(
            familyId: "family-1", actorUID: "user-1", actorMemberId: "parent-1", payload: payload
        )
        store.mutationOperations = [operation]
        store.todos = payload.todos
        return (store, repo)
    }

    private func committedTodo(_ todo: Todo) -> Todo {
        Todo(
            id: todo.id, guideId: todo.guideId, subscriptionId: todo.subscriptionId,
            title: todo.title,
            // A committed Guide row keeps its subject and anchor; dropping them would
            // narrow the chain scope and hide the readiness check under test.
            subjectMemberIdOverride: todo.subjectMemberIdOverride,
            anchorRef: todo.anchorRef,
            scheduleRule: todo.scheduleRule, shiftIntent: todo.shiftIntent,
            sortOrder: todo.sortOrder, windowStart: todo.windowStart, windowEnd: todo.windowEnd,
            precision: todo.precision, dueAt: nil, memo: nil, status: todo.status,
            updatedAt: Date(timeIntervalSince1970: 1), completedAt: nil,
            taskType: todo.taskType, createdAt: nil
        )
    }
}
