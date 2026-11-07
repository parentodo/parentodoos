import Foundation
import Testing
@testable import Parentodo

@Suite("TodoLifecycleViewModel")
struct TodoLifecycleViewModelTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var purgeAt: Date { now.addingTimeInterval(30 * 24 * 60 * 60) }

    @Test("exposes archive restore undo and permanent delete states")
    @MainActor func exposesLifecycleStates() {
        let viewModel = makeViewModel()
        let store = makeStore(repo: MockTodoRepository())

        #expect(viewModel.canArchive(makeTodo(status: .pending)))
        #expect(!viewModel.canArchive(makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending)))
        #expect(viewModel.canRestore(makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .done)))
        #expect(!viewModel.canRestore(makeTodo(status: .archived, pendingPurgeAt: purgeAt)))
        #expect(viewModel.canUndoDelete(makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .skipped)))
        #expect(!viewModel.canUndoDelete(makeTodo(status: .archived, previousStatus: .skipped)))

        let waiting = makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending)
        #expect(viewModel.permanentDeleteState(for: waiting, store: store) == .requiresUndoWindow(purgeAt))
        let eligible = makeTodo(status: .archived, pendingPurgeAt: now, previousStatus: .pending)
        #expect(viewModel.permanentDeleteState(for: eligible, store: store) == .requiresConfirmation)
    }

    @Test("soft delete confirmation archives with pending purge deadline")
    @MainActor func confirmSoftDeleteArchivesTodo() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .pending)]
        let viewModel = makeViewModel()

        viewModel.requestSoftDeleteConfirmation(for: store.todos[0])
        #expect(viewModel.isSoftDeleteConfirmationPresented)
        viewModel.confirmSoftDelete(store: store)

        #expect(!viewModel.isSoftDeleteConfirmationPresented)
        #expect(viewModel.errorMessage == nil)
        try await waitForRepositoryTask()
        #expect(store.todos[0].status == .archived)
        #expect(store.todos[0].previousStatus == .pending)
        let softDeletePurgeAt = try #require(store.todos[0].pendingPurgeAt)
        #expect(softDeletePurgeAt.timeIntervalSinceNow > (29 * 24 * 60 * 60))
        #expect(softDeletePurgeAt.timeIntervalSinceNow <= (30 * 24 * 60 * 60))

        try await waitForRepositoryTask()
        #expect(repo.softDeleteCalled)
        #expect(repo.capturedLifecycleTodoId == "todo-1")
        #expect(repo.capturedActorMemberId == "parent-1")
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
        try await waitForRepositoryTask()
        #expect(repo.archiveCalled)

        store.todos = [makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .skipped)]
        viewModel.restore(store.todos[0], store: store)
        #expect(store.todos[0].status == .skipped)
        try await waitForRepositoryTask()
        #expect(repo.restoreCalled)

        store.todos = [makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending)]
        viewModel.undoDelete(store.todos[0], store: store)
        #expect(store.todos[0].status == .pending)
        try await waitForRepositoryTask()
        #expect(repo.undoDeleteCalled)
    }

    @Test("permanent delete removes eligible archived todo")
    @MainActor func eligiblePermanentDeleteWritesRepository() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .archived, pendingPurgeAt: now, previousStatus: .pending)]
        let viewModel = makeViewModel()

        #expect(viewModel.canRequestPermanentDelete(store.todos[0], store: store))
        viewModel.requestPermanentDeleteConfirmation(for: store.todos[0], store: store)
        viewModel.confirmPermanentDelete(store: store)
        try await waitForRepositoryTask()

        #expect(!viewModel.isPermanentDeleteConfirmationPresented)
        #expect(viewModel.errorMessage == nil)
        #expect(store.todos.isEmpty)
        #expect(repo.permanentDeleteCalled)
        #expect(repo.capturedLifecycleTodoId == "todo-1")
        #expect(repo.capturedActorMemberId == "parent-1")
    }

    @Test("permanent delete blocks early purge and protected archived member")
    @MainActor func permanentDeleteBlocksEarlyAndProtected() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let viewModel = makeViewModel()

        store.todos = [makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending)]
        viewModel.requestPermanentDeleteConfirmation(for: store.todos[0], store: store)
        #expect(!viewModel.isPermanentDeleteConfirmationPresented)
        #expect(viewModel.errorMessage == "Permanent delete is available after the undo window ends.")

        store.members.append(FamilyMemberInfo(
            id: "child-1",
            name: "Child",
            role: MemberRole.child.rawValue,
            gender: "Girl",
            isBorn: true,
            birthDate: nil,
            archivedAt: now,
            archivedBy: "parent-1"
        ))
        let protected = makeTodo(
            status: .archived,
            subjectMemberId: "child-1",
            pendingPurgeAt: now,
            previousStatus: .pending
        )
        #expect(viewModel.permanentDeleteState(
            for: protected,
            store: store
        ) == .unavailable("This Todo must be retained while its archived member history is protected."))

        try await waitForRepositoryTask()
        #expect(!repo.permanentDeleteCalled)
    }

    @MainActor
    private func makeViewModel() -> TodoLifecycleViewModel {
        let viewModel = TodoLifecycleViewModel(nowProvider: { now })
        viewModel.confirmationDismissalDelay = .zero
        return viewModel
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

    private func waitForRepositoryTask() async throws {
        try await Task.sleep(for: .milliseconds(20))
    }
}
