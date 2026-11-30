import Foundation
import Testing
@testable import Parentodo

@Suite("TodoLifecycleViewModel")
struct TodoLifecycleViewModelTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var purgeAt: Date { now.addingTimeInterval(30 * 24 * 60 * 60) }

    @Test("exposes archive restore and undo states")
    @MainActor func exposesLifecycleStates() {
        let viewModel = makeViewModel()

        #expect(viewModel.canArchive(makeTodo(status: .pending)))
        #expect(!viewModel.canArchive(makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending)))
        #expect(viewModel.canRestore(makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .done)))
        #expect(!viewModel.canRestore(makeTodo(status: .archived, pendingPurgeAt: purgeAt)))
        #expect(viewModel.canUndoDelete(makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .skipped)))
        #expect(!viewModel.canUndoDelete(makeTodo(status: .archived, previousStatus: .skipped)))
    }

    @Test("archive restore and undo route through validated store actions")
    @MainActor func archiveRestoreUndoValidatedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let viewModel = makeViewModel()

        store.todos = [makeTodo(status: .done)]
        viewModel.archive(store.todos[0], store: store)
        #expect(store.todos[0].status == .archived)
        #expect(store.todos[0].previousStatus == .done)
        let archivePurgeAt = try #require(store.todos[0].pendingPurgeAt)
        #expect(archivePurgeAt.timeIntervalSinceNow > (29 * 24 * 60 * 60))
        #expect(archivePurgeAt.timeIntervalSinceNow <= (30 * 24 * 60 * 60))
        try await waitForWrite(store, "archive") { repo.archiveCalled }
        #expect(repo.archiveCalled)

        store.todos = [makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .skipped)]
        viewModel.restore(store.todos[0], store: store)
        #expect(store.todos[0].status == .skipped)
        try await waitForWrite(store, "restore") { repo.restoreCalled }
        #expect(repo.restoreCalled)

        store.todos = [makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending)]
        viewModel.undoDelete(store.todos[0], store: store)
        #expect(store.todos[0].status == .pending)
        try await waitForWrite(store, "undo delete") { repo.undoDeleteCalled }
        #expect(repo.undoDeleteCalled)
    }

    @MainActor
    private func makeViewModel() -> TodoLifecycleViewModel {
        TodoLifecycleViewModel(nowProvider: { now })
    }

    @MainActor
    private func makeStore(repo: MockTodoRepository) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            )
        ]
        return store
    }

    private func makeTodo(
        status: TodoStatus,
        subjectMemberId: String? = nil,
        pendingPurgeAt: Date? = nil,
        previousStatus: TodoStatus? = nil
    ) -> Todo {
        Todo(
            id: "todo-1",
            guideId: nil,
            title: "Lifecycle Todo",
            subjectKindOverride: subjectMemberId == nil ? .family : .member,
            subjectMemberIdOverride: subjectMemberId,
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: "2026-05-31",
            windowEnd: "2026-05-31",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: status == .done ? now : nil,
            taskType: nil,
            createdAt: now,
            pendingPurgeAt: pendingPurgeAt,
            previousStatus: previousStatus
        )
    }

    /// Waits until the mock repository saw the write and the store has no write in flight, bounded at 120 s (a wide bound: a loaded Mac must not fail it).
    @MainActor
    private func waitForWrite(_ store: FamilyDataStore, _ name: String, seen: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(120))
        while !(seen() && store.todoMutationOwners.isEmpty && store.permanentDeleteOwners.isEmpty) {
            guard ContinuousClock.now < deadline else {
                let inFlight = store.todoMutationOwners.keys.sorted() + store.permanentDeleteOwners.keys.sorted()
                Issue.record("\(name) not finished in 120 s: repository saw it \(seen()), writes in flight \(inFlight)")
                throw WriteWaitTimeout()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private struct WriteWaitTimeout: Error {}
}
