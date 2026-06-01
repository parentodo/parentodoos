import Foundation
import Testing
@testable import Parentodo

@Suite("TodoLifecycleViewModel")
struct TodoLifecycleViewModelTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("exposes archive restore undo and delete confirmation states")
    @MainActor func exposesLifecycleStates() {
        let viewModel = makeViewModel()

        #expect(viewModel.canArchive(makeTodo(status: .pending)))
        #expect(!viewModel.canArchive(makeTodo(status: .deleted, previousStatus: .pending)))
        #expect(viewModel.canSoftDelete(makeTodo(status: .archived, previousStatus: .pending)))
        #expect(!viewModel.canSoftDelete(makeTodo(status: .deleted, previousStatus: .pending)))
        #expect(viewModel.canRestore(makeTodo(status: .archived, previousStatus: .done)))
        #expect(!viewModel.canRestore(makeTodo(status: .archived)))
        #expect(viewModel.canUndoDelete(makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .skipped)))
        #expect(!viewModel.canUndoDelete(makeTodo(status: .deleted, previousStatus: .skipped)))
        #expect(!viewModel.canUndoDelete(makeTodo(status: .deleted)))
        #expect(!viewModel.canUndoDelete(makeTodo(status: .deleted, previousStatus: .deleted)))

        let todo = makeTodo(status: .pending)
        viewModel.requestSoftDeleteConfirmation(for: todo)
        #expect(viewModel.isSoftDeleteConfirmationPresented)
        #expect(viewModel.pendingSoftDeleteTodo?.id == todo.id)
    }

    @Test("confirm soft delete validates through service before invoking store")
    @MainActor func confirmSoftDeleteInvokesStoreWithUndoState() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .pending)]
        let viewModel = makeViewModel()

        viewModel.requestSoftDeleteConfirmation(for: store.todos[0])
        viewModel.confirmSoftDelete(store: store)

        #expect(!viewModel.isSoftDeleteConfirmationPresented)
        #expect(viewModel.errorMessage == nil)
        #expect(store.todos[0].status == .deleted)
        #expect(store.todos[0].previousStatus == .pending)
        #expect(store.todos[0].deletedAt != nil)
        #expect(store.todos[0].pendingPurgeAt != nil)

        try await waitForRepositoryTask()
        #expect(repo.softDeleteCalled)
        #expect(repo.capturedLifecycleTodoId == "todo-1")
        #expect(repo.capturedActorMemberId == "parent-1")
    }

    @Test("archive restore and undo call store only for service-valid transitions")
    @MainActor func archiveRestoreUndoValidatedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let viewModel = makeViewModel()

        store.todos = [makeTodo(status: .done)]
        viewModel.archive(store.todos[0], store: store)
        #expect(store.todos[0].status == .archived)
        #expect(store.todos[0].previousStatus == .done)
        try await waitForRepositoryTask()
        #expect(repo.archiveCalled)

        store.todos = [makeTodo(status: .archived, previousStatus: .skipped)]
        viewModel.restore(store.todos[0], store: store)
        #expect(store.todos[0].status == .skipped)
        try await waitForRepositoryTask()
        #expect(repo.restoreCalled)

        store.todos = [makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .pending)]
        viewModel.undoDelete(store.todos[0], store: store)
        #expect(store.todos[0].status == .pending)
        try await waitForRepositoryTask()
        #expect(repo.undoDeleteCalled)
    }

    @Test("secondary lifecycle action routes through transition outcomes")
    @MainActor func secondaryLifecycleActionRoutesThroughTransitionOutcomes() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let viewModel = makeViewModel()

        store.todos = [makeTodo(status: .pending)]
        #expect(viewModel.secondaryLifecycleButtonTitle(for: store.todos[0]) == "보관")
        #expect(viewModel.canPerformSecondaryLifecycleAction(store.todos[0]))
        viewModel.performSecondaryLifecycleAction(store.todos[0], store: store)
        #expect(store.todos[0].status == .archived)
        try await waitForRepositoryTask()
        #expect(repo.archiveCalled)

        store.todos = [makeTodo(status: .archived, previousStatus: .done)]
        #expect(viewModel.secondaryLifecycleButtonTitle(for: store.todos[0]) == "복원")
        #expect(viewModel.canPerformSecondaryLifecycleAction(store.todos[0]))
        viewModel.performSecondaryLifecycleAction(store.todos[0], store: store)
        #expect(store.todos[0].status == .done)
        try await waitForRepositoryTask()
        #expect(repo.restoreCalled)

        store.todos = [makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .skipped)]
        #expect(viewModel.secondaryLifecycleButtonTitle(for: store.todos[0]) == "삭제 취소")
        #expect(viewModel.canPerformSecondaryLifecycleAction(store.todos[0]))
        viewModel.performSecondaryLifecycleAction(store.todos[0], store: store)
        #expect(store.todos[0].status == .skipped)
        try await waitForRepositoryTask()
        #expect(repo.undoDeleteCalled)
    }

    @Test("secondary lifecycle action is disabled when service rejects the transition")
    @MainActor func invalidSecondaryLifecycleActionDisabledAndBlockedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .deleted, pendingPurgeAt: nil, previousStatus: .pending)]
        let viewModel = makeViewModel()

        #expect(viewModel.secondaryLifecycleButtonTitle(for: store.todos[0]) == "삭제 취소")
        #expect(!viewModel.canPerformSecondaryLifecycleAction(store.todos[0]))
        viewModel.performSecondaryLifecycleAction(store.todos[0], store: store)
        try await waitForRepositoryTask()

        #expect(store.todos[0].status == .deleted)
        #expect(viewModel.errorMessage == "This deleted Todo is missing its purge deadline.")
        #expect(!repo.undoDeleteCalled)
    }

    @Test("invalid restore is blocked before repository save with user-visible error")
    @MainActor func invalidRestoreBlockedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .archived)]
        let viewModel = makeViewModel()

        viewModel.restore(store.todos[0], store: store)
        try await waitForRepositoryTask()

        #expect(store.todos[0].status == .archived)
        #expect(viewModel.errorMessage == "This Todo cannot be restored because its previous status is missing.")
        #expect(!repo.restoreCalled)
    }

    @Test("invalid archive is disabled and blocked before repository save")
    @MainActor func invalidArchiveDisabledAndBlockedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .pending)]
        let viewModel = makeViewModel()

        #expect(!viewModel.canArchive(store.todos[0]))
        viewModel.archive(store.todos[0], store: store)
        try await waitForRepositoryTask()

        #expect(store.todos[0].status == .deleted)
        #expect(viewModel.errorMessage == "This Todo cannot be moved to the requested lifecycle state.")
        #expect(!repo.archiveCalled)
    }

    @Test("invalid soft delete is disabled and blocked before repository save")
    @MainActor func invalidSoftDeleteDisabledAndBlockedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .pending)]
        let viewModel = makeViewModel()

        #expect(!viewModel.canSoftDelete(store.todos[0]))
        viewModel.requestSoftDeleteConfirmation(for: store.todos[0])
        #expect(!viewModel.isSoftDeleteConfirmationPresented)
        #expect(viewModel.errorMessage == "This Todo cannot be moved to the requested lifecycle state.")

        viewModel.confirmSoftDelete(store: store)
        try await waitForRepositoryTask()

        #expect(store.todos[0].status == .deleted)
        #expect(!repo.softDeleteCalled)
    }

    @Test("invalid restore is disabled and blocked before repository save")
    @MainActor func invalidRestoreDisabledAndBlockedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .archived, previousStatus: .deleted)]
        let viewModel = makeViewModel()

        #expect(!viewModel.canRestore(store.todos[0]))
        viewModel.restore(store.todos[0], store: store)
        try await waitForRepositoryTask()

        #expect(store.todos[0].status == .archived)
        #expect(viewModel.errorMessage == "This Todo cannot be restored because its previous status is missing.")
        #expect(!repo.restoreCalled)
    }

    @Test("invalid undo delete is disabled and blocked before repository save")
    @MainActor func invalidUndoDeleteDisabledAndBlockedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .deleted, pendingPurgeAt: now)]
        let viewModel = makeViewModel()

        #expect(!viewModel.canUndoDelete(store.todos[0]))
        viewModel.undoDelete(store.todos[0], store: store)
        try await waitForRepositoryTask()

        #expect(store.todos[0].status == .deleted)
        #expect(viewModel.errorMessage == "This Todo cannot be restored because its previous status is missing.")
        #expect(!repo.undoDeleteCalled)
    }

    @Test("permanent delete requires elapsed undo window and blocks archived member history")
    @MainActor func permanentDeleteStateUsesTransitionService() {
        let viewModel = makeViewModel()
        let store = makeStore(repo: MockTodoRepository())

        let waiting = makeTodo(
            status: .deleted,
            pendingPurgeAt: now.addingTimeInterval(1),
            previousStatus: .pending
        )
        #expect(
            viewModel.permanentDeleteState(
                for: waiting,
                store: store
            ) == .requiresUndoWindow(now.addingTimeInterval(1))
        )

        let eligible = makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .pending)
        #expect(viewModel.permanentDeleteState(for: eligible, store: store) == .requiresConfirmation)
        viewModel.requestPermanentDeleteConfirmation(for: eligible, store: store)
        #expect(viewModel.isPermanentDeleteConfirmationPresented)

        store.members = [
            FamilyMemberInfo(
                id: "child-1",
                name: "Child",
                role: MemberRole.child.rawValue,
                gender: "Girl",
                isBorn: true,
                birthDate: nil,
                archivedAt: now,
                archivedBy: "parent-1"
            )
        ]
        let protected = makeTodo(
            status: .deleted,
            subjectMemberId: "child-1",
            pendingPurgeAt: now,
            previousStatus: .pending
        )
        #expect(viewModel.permanentDeleteState(
            for: protected,
            store: store
        ) == .unavailable("This Todo must be retained while its archived member history is protected."))
    }

    @Test("invalid permanent delete is disabled and blocked before repository save")
    @MainActor func invalidPermanentDeleteDisabledAndBlockedBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [
            makeTodo(
                status: .deleted,
                pendingPurgeAt: now.addingTimeInterval(1),
                previousStatus: .pending
            )
        ]
        let viewModel = makeViewModel()

        #expect(!viewModel.canRequestPermanentDelete(store.todos[0], store: store))
        viewModel.requestPermanentDeleteConfirmation(for: store.todos[0], store: store)
        #expect(!viewModel.isPermanentDeleteConfirmationPresented)
        #expect(viewModel.errorMessage == "Permanent delete is available after the undo window ends.")

        viewModel.confirmPermanentDelete(store: store)
        try await waitForRepositoryTask()

        #expect(store.todos.count == 1)
        #expect(store.todos[0].status == .deleted)
        #expect(!repo.permanentDeleteCalled)
    }

    @Test("permanent delete confirmation revalidates latest store state before repository save")
    @MainActor func permanentDeleteConfirmRevalidatesBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .pending)]
        let viewModel = makeViewModel()

        viewModel.requestPermanentDeleteConfirmation(for: store.todos[0], store: store)
        #expect(viewModel.isPermanentDeleteConfirmationPresented)

        store.todos = [
            makeTodo(
                status: .deleted,
                pendingPurgeAt: now.addingTimeInterval(1),
                previousStatus: .pending
            )
        ]
        viewModel.confirmPermanentDelete(store: store)
        try await waitForRepositoryTask()

        #expect(!viewModel.isPermanentDeleteConfirmationPresented)
        #expect(viewModel.errorMessage == "Permanent delete is available after the undo window ends.")
        #expect(store.todos.count == 1)
        #expect(!repo.permanentDeleteCalled)
    }

    @Test("eligible permanent delete removes todo and writes through repository")
    @MainActor func eligiblePermanentDeleteWritesRepository() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .pending)]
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
            archivedAt: status == .archived ? now : nil,
            archivedBy: status == .archived ? "parent-1" : nil,
            deletedAt: status == .deleted ? now : nil,
            pendingPurgeAt: pendingPurgeAt,
            previousStatus: previousStatus
        )
    }

    private func waitForRepositoryTask() async throws {
        try await Task.sleep(for: .milliseconds(20))
    }
}
