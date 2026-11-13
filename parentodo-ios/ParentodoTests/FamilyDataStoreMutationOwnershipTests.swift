import Foundation
import Testing
@testable import Parentodo

@Suite("FamilyDataStore mutation ownership", .serialized) @MainActor
struct FamilyDataStoreMutationOwnershipTests {
    @Test("delayed toggle failure follows the Todo through snapshot reorder")
    func toggleFailureAfterReorder() async throws {
        let (store, repo) = makeStore()
        let original = makeTodo(id: "target")
        let sibling = makeTodo(id: "sibling")
        store.todos = [original, sibling]
        let gate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await gate.run() }

        let task = try #require(store.toggleTodo("target", occurredOn: "2026-06-02"))
        await gate.waitUntilStarted()
        store.todos.reverse()
        gate.fail()
        await task.value

        #expect(store.todos == [sibling, original])
        #expect(store.lastError == MutationOwnershipFailure().localizedDescription)
    }

    @Test("delayed toggle failure does not resurrect a removed Todo")
    func toggleFailureAfterRemoval() async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target")]
        let gate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await gate.run() }

        let task = try #require(store.toggleTodo("target"))
        await gate.waitUntilStarted()
        store.todos = []
        gate.fail()
        await task.value

        #expect(store.todos.isEmpty)
        #expect(store.lastError == MutationOwnershipFailure().localizedDescription)
    }

    @Test("delayed toggle failure preserves a newer authoritative revision")
    func toggleFailurePreservesNewerSnapshot() async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target")]
        let gate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await gate.run() }

        let task = try #require(store.toggleTodo("target"))
        await gate.waitUntilStarted()
        let authoritative = makeTodo(id: "target", status: .done, revision: 2)
        store.todos = [authoritative]
        gate.fail()
        await task.value

        #expect(store.todos == [authoritative])
        #expect(store.lastError == MutationOwnershipFailure().localizedDescription)
    }

    @Test("a failed older undo cannot overwrite a later successful completion")
    func olderFailurePreservesLaterSuccessfulToggle() async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target", status: .done)]
        let gate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await gate.run() }
        let older = try #require(store.toggleTodo("target"))
        await gate.waitUntilStarted()

        repo.toggleStatusHandler = nil
        let later = try #require(store.toggleTodo("target", occurredOn: "2026-06-03"))
        await later.value
        let successful = store.todos
        gate.fail()
        await older.value

        #expect(store.todos == successful)
        #expect(store.todos.first?.occurredOn == "2026-06-03")
        #expect(store.lastError == nil)
    }

    @Test("overlapping completion and Undo both failing restore the original Todo", arguments: [false, true])
    func overlappingToggleFailures(undoFailsFirst: Bool) async throws {
        let (store, repo) = makeStore()
        let original = makeTodo(id: "target")
        store.todos = [original]
        let completionGate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await completionGate.run() }
        let completion = try #require(store.toggleTodo("target"))
        await completionGate.waitUntilStarted()
        let undoGate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await undoGate.run() }
        let undo = try #require(store.toggleTodo("target"))
        await undoGate.waitUntilStarted()

        if undoFailsFirst {
            undoGate.fail()
            await undo.value
            completionGate.fail()
            await completion.value
        } else {
            completionGate.fail()
            await completion.value
            undoGate.fail()
            await undo.value
        }
        #expect(store.todos == [original])
        #expect(store.todoMutationOwners.isEmpty)
    }

    @Test("a successful Undo survives an older completion failure in either order", arguments: [false, true])
    func overlappingUndoSuccess(undoFinishesFirst: Bool) async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target")]
        let completionGate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await completionGate.run() }
        let completion = try #require(store.toggleTodo("target"))
        await completionGate.waitUntilStarted()
        let undoGate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await undoGate.run() }
        let undo = try #require(store.toggleTodo("target"))
        await undoGate.waitUntilStarted()
        let successful = store.todos
        if undoFinishesFirst {
            undoGate.succeed(())
            await undo.value
            completionGate.fail()
            await completion.value
        } else {
            completionGate.fail()
            await completion.value
            undoGate.succeed(())
            await undo.value
        }
        #expect(store.todos == successful)
        #expect(store.lastError == nil)
        #expect(store.todoMutationOwners.isEmpty)
    }

    @Test("failed Undo preserves a successful older completion in either order", arguments: [false, true])
    func overlappingCompletionSuccess(undoFinishesFirst: Bool) async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target")]
        let completionGate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await completionGate.run() }
        let completion = try #require(store.toggleTodo("target"))
        await completionGate.waitUntilStarted()
        let successful = store.todos
        let undoGate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await undoGate.run() }
        let undo = try #require(store.toggleTodo("target"))
        await undoGate.waitUntilStarted()
        if undoFinishesFirst {
            undoGate.fail()
            await undo.value
            completionGate.succeed(())
            await completion.value
        } else {
            completionGate.succeed(())
            await completion.value
            undoGate.fail()
            await undo.value
        }
        #expect(store.todos == successful)
        #expect(store.todoMutationOwners.isEmpty)
    }

    @Test("overlapping failures preserve newer snapshots and replacement sessions", ProcessWideStateSerialized(), arguments: [false, true])
    func overlappingFailuresAfterReplacement(resetSession: Bool) async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target")]
        let completionGate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await completionGate.run() }
        let completion = try #require(store.toggleTodo("target"))
        await completionGate.waitUntilStarted()
        let undoGate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await undoGate.run() }
        let undo = try #require(store.toggleTodo("target"))
        await undoGate.waitUntilStarted()
        if resetSession {
            store.resetSession()
            configureActor(store)
        }
        let replacement = makeTodo(id: "target", status: .done, revision: 99)
        store.todos = [replacement]
        undoGate.fail()
        await undo.value
        completionGate.fail()
        await completion.value
        #expect(store.todos == [replacement])
        #expect(store.todoMutationOwners.isEmpty)
        if resetSession { #expect(store.lastError == nil) }
    }

    @Test("old session failure cannot change the same Todo in a new session", ProcessWideStateSerialized())
    func toggleFailureAfterSessionReset() async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target")]
        let gate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await gate.run() }
        let task = try #require(store.toggleTodo("target"))
        await gate.waitUntilStarted()
        let newSessionTodos = store.todos

        store.resetSession()
        configureActor(store)
        store.todos = newSessionTodos
        gate.fail()
        await task.value

        #expect(store.todos == newSessionTodos)
        #expect(store.lastError == nil)
    }

    @Test("rollback token loses ownership after an ABA replacement")
    func rollbackDoesNotUseEqualityAsOwnership() {
        let (store, _) = makeStore()
        let previous = makeTodo(id: "target")
        let optimistic = makeTodo(id: "target", status: .done)
        store.todos = [previous]
        let token = store.applyOptimisticTodoMutation(previous: previous, optimistic: optimistic)
        store.todos = [previous]
        store.todos = [optimistic]

        #expect(store.rollbackTodoMutation(token) == false)
        #expect(store.todos == [optimistic])
    }

    @Test("chain failure preserves a newer authoritative snapshot")
    func chainFailurePreservesNewerSnapshot() async {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target")]
        let gate = DeferredTodoMutation<[Todo]>()
        repo.chainShiftHandler = { try await gate.run() }
        let task = Task { await store.applyShiftWithChain(todoId: "target", deltaDays: 1) }
        await gate.waitUntilStarted()
        let authoritative = makeTodo(id: "target", revision: 2)
        store.todos = [authoritative]
        gate.fail()
        await task.value

        #expect(store.todos == [authoritative])
        #expect(store.lastError == MutationOwnershipFailure().localizedDescription)
    }

    @Test("chain success cannot apply committed data to a replacement session", ProcessWideStateSerialized())
    func chainSuccessAfterSessionReset() async {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target")]
        let gate = DeferredTodoMutation<[Todo]>()
        repo.chainShiftHandler = { try await gate.run() }
        let task = Task { await store.applyShiftWithChain(todoId: "target", deltaDays: 1) }
        await gate.waitUntilStarted()
        let newSessionTodos = store.todos
        store.resetSession()
        configureActor(store)
        store.todos = newSessionTodos
        gate.succeed([makeTodo(id: "target", revision: 3)])
        await task.value

        #expect(store.todos == newSessionTodos)
        #expect(store.lastError == nil)
    }

    @Test("oversized Activity keeps the editor open and explains how to reduce the change")
    func oversizedActivityExplainsRecovery() async {
        let (store, repo) = makeStore()
        let original = makeTodo(id: "target")
        store.todos = [original]
        repo.chainShiftHandler = { throw TodoLifecycleAPIError.activityTooLarge }
        let editor = ScheduleEditViewModel(todo: original, store: store, now: fixedNow())
        editor.shiftDays = 1
        await editor.executeShift(mode: .withChain)
        #expect(store.todos == [original])
        #expect(editor.errorMessage == TodoLifecycleAPIError.activityTooLarge.errorDescription)
        #expect(!editor.isDismissed)
    }

    @Test("operation snapshot keeps the optimistic toggle until the server commit")
    func operationSnapshotKeepsOptimisticToggle() async throws {
        let (store, repo) = makeStore()
        try await store.prepareFamilyContext(familyId: "family-1", uid: "user-1")
        configureActor(store)
        let pending = makeTodo(id: "target")
        repo.emitTodos([pending])
        let gate = DeferredTodoMutation<Void>()
        repo.toggleStatusHandler = { try await gate.run() }

        let task = try #require(store.toggleTodo("target", occurredOn: "2026-06-01"))
        await gate.waitUntilStarted()
        repo.emitOperations([])
        #expect(store.todos.first?.status == .done)
        gate.succeed(())
        await task.value
        #expect(store.todos.first?.status == .done)
    }

    @Test("operation listener refresh cannot suppress a failed shift or dismiss its editor")
    func editorFailureAfterOperationSnapshot() async throws {
        let (store, repo) = makeStore()
        try await store.prepareFamilyContext(familyId: "family-1", uid: "user-1")
        configureActor(store)
        let original = makeTodo(id: "target")
        repo.emitTodos([original])
        let gate = DeferredTodoMutation<[Todo]>()
        repo.chainShiftHandler = { try await gate.run() }
        let editor = ScheduleEditViewModel(todo: original, store: store, now: fixedNow())
        editor.shiftDays = 1
        let task = Task { await editor.executeShift(mode: .withChain) }
        await gate.waitUntilStarted()
        repo.emitOperations([])
        gate.fail()
        await task.value
        #expect(store.todos == [original])
        #expect(editor.errorMessage == MutationOwnershipFailure().localizedDescription)
        #expect(!editor.isDismissed)
    }

    @Test("a successful shift reconciles its committed schedule after an operation-only refresh")
    func editorSuccessAfterOperationSnapshot() async throws {
        let (store, repo) = makeStore()
        try await store.prepareFamilyContext(familyId: "family-1", uid: "user-1")
        configureActor(store)
        let original = makeTodo(id: "target")
        repo.emitTodos([original])
        let gate = DeferredTodoMutation<[Todo]>()
        repo.chainShiftHandler = { try await gate.run() }
        let editor = ScheduleEditViewModel(todo: original, store: store, now: fixedNow())
        editor.shiftDays = 1
        let task = Task { await editor.executeShift(mode: .withChain) }
        await gate.waitUntilStarted()
        repo.emitOperations([])
        var committed = makeTodo(id: "target", revision: 3)
        committed.windowStart = "2026-06-02"
        committed.windowEnd = "2026-06-03"
        gate.succeed([committed])
        await task.value
        #expect(store.todos == [committed])
        #expect(editor.errorMessage == nil)
        #expect(editor.isDismissed)
    }

    @Test("a successful shift preserves a newer listener revision and dismisses its editor")
    func editorSuccessAfterAuthoritativeSnapshot() async throws {
        let (store, repo) = makeStore()
        try await store.prepareFamilyContext(familyId: "family-1", uid: "user-1")
        configureActor(store)
        let original = makeTodo(id: "target")
        repo.emitTodos([original])
        let gate = DeferredTodoMutation<[Todo]>()
        repo.chainShiftHandler = { try await gate.run() }
        let editor = ScheduleEditViewModel(todo: original, store: store, now: fixedNow())
        editor.shiftDays = 1
        let task = Task { await editor.executeShift(mode: .withChain) }
        await gate.waitUntilStarted()
        let authoritative = makeTodo(id: "target", revision: 4)
        repo.emitTodos([authoritative])
        gate.succeed([makeTodo(id: "target", revision: 3)])
        await task.value
        #expect(store.todos == [authoritative])
        #expect(editor.errorMessage == nil)
        #expect(editor.isDismissed)
    }

    @Test("permanent delete failure cannot resurrect an authoritatively removed Todo")
    func permanentDeleteFailureAfterAuthoritativeRemoval() async throws {
        let (store, repo) = makeStore()
        try await store.prepareFamilyContext(familyId: "family-1", uid: "user-1")
        configureActor(store)
        let removed = makeTodo(id: "target", status: .archived, pendingPurgeAt: Date(timeIntervalSince1970: 1))
        repo.emitTodos([removed])
        let gate = DeferredTodoMutation<Void>()
        repo.permanentDeleteHandler = { try await gate.run() }
        let task = try #require(store.permanentlyDeleteTodo("target"))
        await gate.waitUntilStarted()
        repo.emitTodos([])
        gate.fail()
        await task.value
        #expect(store.todos.isEmpty)
        #expect(store.lastError == MutationOwnershipFailure().localizedDescription)
    }

    @Test("detail edit applies optimistically and persists the fields")
    func detailEditAppliesOptimistically() async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target", guideId: nil)]
        let gate = DeferredTodoMutation<Void>()
        repo.updateTodoDetailsHandler = { try await gate.run() }

        let task = try #require(store.updateTodoDetails("target", title: "New title", memo: "New memo"))
        await gate.waitUntilStarted()

        #expect(store.todos.first?.title == "New title")
        #expect(store.todos.first?.memo == "New memo")
        #expect(repo.capturedTodoDetails?.title == "New title")
        #expect(repo.capturedTodoDetails?.memo == "New memo")

        gate.succeed(())
        await task.value
        #expect(store.todos.first?.title == "New title")
        #expect(store.lastError == nil)
        #expect(store.todoMutationOwners.isEmpty)
    }

    @Test("a failed detail edit restores the previous title and memo")
    func detailEditRollsBackOnFailure() async throws {
        let (store, repo) = makeStore()
        let original = makeTodo(id: "target", guideId: nil)
        store.todos = [original]
        let gate = DeferredTodoMutation<Void>()
        repo.updateTodoDetailsHandler = { try await gate.run() }

        let task = try #require(store.updateTodoDetails("target", title: "New title", memo: "New memo"))
        await gate.waitUntilStarted()
        gate.fail()
        await task.value

        #expect(store.todos == [original])
        #expect(store.lastError == MutationOwnershipFailure().localizedDescription)
        #expect(store.todoMutationOwners.isEmpty)
    }

    @Test("a vanished Todo reports the missing row instead of a stale error")
    func detailEditReportsVanishedTodo() {
        let (store, repo) = makeStore()
        let original = makeTodo(id: "target", guideId: nil)
        store.todos = [original]
        store.lastError = "Earlier unrelated failure."

        let task = store.updateTodoDetails("gone", title: "New title", memo: nil)

        #expect(task == nil)
        #expect(store.lastError == FamilyDataStore.todoUnavailableMessage)
        #expect(repo.capturedTodoDetails == nil)
        #expect(store.todos == [original])
    }

    @Test("a Guide Todo is rejected before any write")
    func detailEditRejectsGuideTodo() {
        let (store, repo) = makeStore()
        let original = makeTodo(id: "target")
        store.todos = [original]

        let task = store.updateTodoDetails("target", title: "New title", memo: nil)

        #expect(task == nil)
        #expect(store.lastError == "Only Todos you created can be edited.")
        #expect(repo.capturedTodoDetails == nil)
        #expect(store.todos == [original])
    }

    @Test("a failed older detail edit keeps a newer successful title")
    func overlappingDetailEditsPreserveNewerTitle() async throws {
        let (store, repo) = makeStore()
        store.todos = [makeTodo(id: "target", guideId: nil)]
        let olderGate = DeferredTodoMutation<Void>()
        repo.updateTodoDetailsHandler = { try await olderGate.run() }
        let older = try #require(store.updateTodoDetails("target", title: "Older", memo: "one"))
        await olderGate.waitUntilStarted()

        let newerGate = DeferredTodoMutation<Void>()
        repo.updateTodoDetailsHandler = { try await newerGate.run() }
        let newer = try #require(store.updateTodoDetails("target", title: "Newer", memo: "two"))
        await newerGate.waitUntilStarted()

        newerGate.succeed(())
        await newer.value
        olderGate.fail()
        await older.value

        #expect(store.todos.first?.title == "Newer")
        #expect(store.todos.first?.memo == "two")
        #expect(store.lastError == nil)
    }

    private func makeStore() -> (FamilyDataStore, MockTodoRepository) {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        configureActor(store)
        return (store, repo)
    }

    private func configureActor(_ store: FamilyDataStore) {
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [FamilyMemberInfo(
            id: "parent-1", name: "Parent", role: "parent", gender: "female",
            isBorn: true, birthDate: nil, userId: "user-1"
        )]
    }

    private func makeTodo(
        id: String, status: TodoStatus = .pending, revision: Int = 1, pendingPurgeAt: Date? = nil,
        guideId: String? = "guide-1"
    ) -> Todo {
        Todo(
            id: id, guideId: guideId, subscriptionId: guideId == nil ? nil : "guide-1__child-1",
            title: "Todo \(id)", scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            sortOrder: 1, windowStart: "2026-06-01", windowEnd: "2026-06-02", precision: .day,
            dueAt: nil, memo: nil, status: status, updatedAt: Date(timeIntervalSince1970: Double(revision)),
            completedBy: status == .done ? "original-parent" : nil,
            completedAt: status == .done ? Date(timeIntervalSince1970: 1) : nil,
            occurredOn: status == .done ? "2026-06-01" : nil, taskType: nil, createdAt: nil,
            pendingPurgeAt: pendingPurgeAt, previousStatus: status == .archived ? .pending : nil
        )
    }
}

@MainActor
private final class DeferredTodoMutation<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var started: CheckedContinuation<Void, Never>?

    func run() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            started?.resume()
            started = nil
        }
    }

    func waitUntilStarted() async {
        if continuation != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func fail() {
        continuation?.resume(throwing: MutationOwnershipFailure())
        continuation = nil
    }

    func succeed(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

private struct MutationOwnershipFailure: LocalizedError {
    var errorDescription: String? { "Injected delayed mutation failure." }
}
