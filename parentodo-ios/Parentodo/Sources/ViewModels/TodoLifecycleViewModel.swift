import Foundation
import Observation

@Observable @MainActor
final class TodoLifecycleViewModel {
    var pendingArchiveTodo: Todo?
    var errorMessage: String?

    let transitionService: TodoStatusTransitionService
    let nowProvider: () -> Date

    init(
        transitionService: TodoStatusTransitionService = TodoStatusTransitionService(),
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.transitionService = transitionService
        self.nowProvider = nowProvider
    }

    var isArchiveConfirmationPresented: Bool {
        pendingArchiveTodo != nil
    }

    func requestArchiveConfirmation(for todo: Todo) {
        errorMessage = nil
        guard canArchive(todo) else {
            errorMessage = AppStrings.home("home.archive.unavailable", defaultValue: "This todo cannot be archived.")
            return
        }
        pendingArchiveTodo = todo
    }

    func cancelArchiveConfirmation() {
        pendingArchiveTodo = nil
    }

    func confirmArchive(store: FamilyDataStore) {
        guard let todo = pendingArchiveTodo else { return }
        // Dismiss and mutate in the same run loop turn: the store applies the row change
        // optimistically and owns the reconnect rollback, so there is nothing to wait for.
        pendingArchiveTodo = nil
        archive(todo, store: store)
    }

    func canArchive(_ todo: Todo) -> Bool {
        canApply(.archive, to: todo)
    }

    func canRestore(_ todo: Todo, store: FamilyDataStore? = nil) -> Bool {
        canApply(.restore, to: todo, store: store)
    }

    func canUndoDelete(_ todo: Todo, store: FamilyDataStore? = nil) -> Bool {
        canApply(.undoDelete, to: todo, store: store)
    }

    func archiveButtonTitle(for todo: Todo) -> String {
        todo.status == .archived
            ? AppStrings.home("home.lifecycle.archived", defaultValue: "Archived")
            : AppStrings.home("home.lifecycle.archive", defaultValue: "Archive")
    }

    func restoreButtonTitle(for todo: Todo) -> String {
        AppStrings.common("app.action.restore", defaultValue: "Restore")
    }

    func secondaryLifecycleButtonTitle(for todo: Todo) -> String {
        switch todo.status {
        case .archived:
            return restoreButtonTitle(for: todo)
        case .pending, .done, .skipped:
            return archiveButtonTitle(for: todo)
        }
    }

    func canPerformSecondaryLifecycleAction(_ todo: Todo, store: FamilyDataStore? = nil) -> Bool {
        switch todo.status {
        case .archived:
            return canRestore(todo, store: store)
        case .pending, .done, .skipped:
            return canArchive(todo)
        }
    }

    func archive(_ todo: Todo, store: FamilyDataStore) {
        runValidatedTransition(store: store, todo: todo) { service, actor, now, _ in
            _ = try service.archive(todo: todo, actorMemberId: actor, now: now)
            store.archiveTodo(todo.id)
        }
    }

    func restore(_ todo: Todo, store: FamilyDataStore) {
        runValidatedTransition(store: store, todo: todo) { service, actor, now, protected in
            _ = try service.restore(
                todo: todo,
                actorMemberId: actor,
                now: now,
                archivedMemberProtected: protected
            )
            store.restoreTodo(todo.id)
        }
    }

    func undoDelete(_ todo: Todo, store: FamilyDataStore) {
        runValidatedTransition(store: store, todo: todo) { service, actor, now, protected in
            _ = try service.undoDelete(
                todo: todo,
                actorMemberId: actor,
                now: now,
                archivedMemberProtected: protected
            )
            store.undoDeleteTodo(todo.id)
        }
    }

    func performSecondaryLifecycleAction(_ todo: Todo, store: FamilyDataStore) {
        switch todo.status {
        case .archived:
            restore(todo, store: store)
        case .pending, .done, .skipped:
            archive(todo, store: store)
        }
    }

}
