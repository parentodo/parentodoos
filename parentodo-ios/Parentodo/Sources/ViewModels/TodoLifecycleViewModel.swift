import Foundation
import Observation

enum PermanentDeleteUIState: Equatable {
    case unavailable(String)
    case requiresUndoWindow(Date)
    case requiresConfirmation
}

@Observable @MainActor
final class TodoLifecycleViewModel {
    var pendingSoftDeleteTodo: Todo?
    var pendingArchiveTodo: Todo?
    var pendingPermanentDeleteTodo: Todo?
    var errorMessage: String?

    /// Time the alert is given to dismiss before the row mutates. The alert has no completion
    /// callback, so the mutation waits behind this delay instead of racing the dismissal.
    var confirmationDismissalDelay: Duration = .milliseconds(300)

    let transitionService: TodoStatusTransitionService
    let nowProvider: () -> Date

    init(
        transitionService: TodoStatusTransitionService = TodoStatusTransitionService(),
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.transitionService = transitionService
        self.nowProvider = nowProvider
    }

    var isSoftDeleteConfirmationPresented: Bool {
        pendingSoftDeleteTodo != nil
    }

    var isPermanentDeleteConfirmationPresented: Bool {
        pendingPermanentDeleteTodo != nil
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
        // Dismiss first, then mutate. Applying the optimistic row removal synchronously made the row
        // slide out while the alert was still on screen, so the dismissal looked like it followed the
        // list instead of preceding it.
        pendingArchiveTodo = nil
        Task { @MainActor in
            if confirmationDismissalDelay > .zero {
                try? await Task.sleep(for: confirmationDismissalDelay)
            }
            archive(todo, store: store)
        }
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

    func canSoftDelete(_ todo: Todo, store: FamilyDataStore? = nil) -> Bool {
        canApply(.softDelete, to: todo, store: store)
    }

    func canRequestPermanentDelete(_ todo: Todo, store: FamilyDataStore) -> Bool {
        permanentDeleteState(for: todo, store: store) == .requiresConfirmation
    }

    func softDeleteButtonTitle(for todo: Todo) -> String {
        AppStrings.home("home.lifecycle.delete", defaultValue: "Delete")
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

    func requestSoftDeleteConfirmation(for todo: Todo, store: FamilyDataStore? = nil) {
        errorMessage = nil
        do {
            _ = try transitionService.softDelete(
                todo: todo,
                actorMemberId: "preview",
                now: nowProvider(),
                archivedMemberProtected: archivedMemberProtected(todo, store: store)
            )
            pendingSoftDeleteTodo = todo
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func cancelSoftDeleteConfirmation() {
        pendingSoftDeleteTodo = nil
    }

    func confirmSoftDelete(store: FamilyDataStore) {
        guard let todo = pendingSoftDeleteTodo else { return }
        pendingSoftDeleteTodo = nil
        Task { @MainActor in
            if confirmationDismissalDelay > .zero {
                try? await Task.sleep(for: confirmationDismissalDelay)
            }
            runValidatedTransition(store: store, todo: todo) { service, actor, now, protected in
                _ = try service.softDelete(
                    todo: todo,
                    actorMemberId: actor,
                    now: now,
                    archivedMemberProtected: protected
                )
                store.softDeleteTodo(todo.id)
            }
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
