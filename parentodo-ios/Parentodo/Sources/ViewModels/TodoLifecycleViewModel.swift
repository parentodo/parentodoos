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
    var pendingPermanentDeleteTodo: Todo?
    var errorMessage: String?

    private let transitionService: TodoStatusTransitionService
    private let nowProvider: () -> Date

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
        todo.status == .deleted
            ? AppStrings.localized("home.lifecycle.permanent_delete", defaultValue: "Permanent Delete")
            : AppStrings.localized("home.lifecycle.delete", defaultValue: "Delete")
    }

    func archiveButtonTitle(for todo: Todo) -> String {
        todo.status == .archived
            ? AppStrings.localized("home.lifecycle.archived", defaultValue: "Archived")
            : AppStrings.localized("home.lifecycle.archive", defaultValue: "Archive")
    }

    func restoreButtonTitle(for todo: Todo) -> String {
        todo.status == .deleted
            ? AppStrings.localized("home.lifecycle.undo_delete", defaultValue: "Undo Delete")
            : AppStrings.localized("app.action.restore", defaultValue: "Restore")
    }

    func secondaryLifecycleButtonTitle(for todo: Todo) -> String {
        switch todo.status {
        case .archived, .deleted:
            return restoreButtonTitle(for: todo)
        case .pending, .open, .done, .skipped:
            return archiveButtonTitle(for: todo)
        }
    }

    func canPerformSecondaryLifecycleAction(_ todo: Todo, store: FamilyDataStore? = nil) -> Bool {
        switch todo.status {
        case .archived:
            return canRestore(todo, store: store)
        case .deleted:
            return canUndoDelete(todo, store: store)
        case .pending, .open, .done, .skipped:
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
        runValidatedTransition(store: store, todo: todo) { service, actor, now, protected in
            _ = try service.softDelete(
                todo: todo,
                actorMemberId: actor,
                now: now,
                archivedMemberProtected: protected
            )
            store.softDeleteTodo(todo.id)
        }
        pendingSoftDeleteTodo = nil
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
        case .deleted:
            undoDelete(todo, store: store)
        case .pending, .open, .done, .skipped:
            archive(todo, store: store)
        }
    }

    func permanentDeleteState(for todo: Todo, store: FamilyDataStore) -> PermanentDeleteUIState {
        switch transitionService.purgeConfirmationState(
            todo: todo,
            now: nowProvider(),
            archivedMemberProtected: isArchivedMemberProtected(todo, store: store)
        ) {
        case .requiresConfirmation:
            return .requiresConfirmation
        case let .requiresUndoWindow(pendingPurgeAt):
            return .requiresUndoWindow(pendingPurgeAt)
        case let .unavailable(message):
            return .unavailable(message)
        }
    }

    func requestPermanentDeleteConfirmation(for todo: Todo, store: FamilyDataStore) {
        errorMessage = nil
        switch permanentDeleteState(for: todo, store: store) {
        case .requiresConfirmation:
            pendingPermanentDeleteTodo = todo
        case .requiresUndoWindow:
            errorMessage = "Permanent delete is available after the undo window ends."
        case let .unavailable(message):
            errorMessage = message
        }
    }

    func cancelPermanentDeleteConfirmation() {
        pendingPermanentDeleteTodo = nil
    }

    func confirmPermanentDelete(store: FamilyDataStore) {
        guard let todo = pendingPermanentDeleteTodo else { return }
        let latestTodo = store.todos.first { $0.id == todo.id } ?? todo
        errorMessage = nil
        switch permanentDeleteState(for: latestTodo, store: store) {
        case .requiresConfirmation:
            do {
                _ = try store.currentActorMemberId()
                store.permanentlyDeleteTodo(latestTodo.id, now: nowProvider())
                pendingPermanentDeleteTodo = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        case .requiresUndoWindow:
            errorMessage = "Permanent delete is available after the undo window ends."
            pendingPermanentDeleteTodo = nil
        case let .unavailable(message):
            errorMessage = message
            pendingPermanentDeleteTodo = nil
        }
    }

    private func runValidatedTransition(
        store: FamilyDataStore,
        todo: Todo,
        action: (TodoStatusTransitionService, String, Date, Bool) throws -> Void
    ) {
        errorMessage = nil
        do {
            let actorMemberId = try store.currentActorMemberId()
            try action(
                transitionService,
                actorMemberId,
                nowProvider(),
                archivedMemberProtected(todo, store: store)
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func canApply(_ action: TodoLifecycleAction, to todo: Todo, store: FamilyDataStore? = nil) -> Bool {
        do {
            switch action {
            case .archive:
                _ = try transitionService.archive(
                    todo: todo,
                    actorMemberId: "preview",
                    now: nowProvider()
                )
            case .restore:
                _ = try transitionService.restore(
                    todo: todo,
                    actorMemberId: "preview",
                    now: nowProvider(),
                    archivedMemberProtected: archivedMemberProtected(todo, store: store)
                )
            case .softDelete:
                _ = try transitionService.softDelete(
                    todo: todo,
                    actorMemberId: "preview",
                    now: nowProvider(),
                    archivedMemberProtected: archivedMemberProtected(todo, store: store)
                )
            case .undoDelete:
                _ = try transitionService.undoDelete(
                    todo: todo,
                    actorMemberId: "preview",
                    now: nowProvider(),
                    archivedMemberProtected: archivedMemberProtected(todo, store: store)
                )
            case .purge:
                return false
            }
            return true
        } catch {
            return false
        }
    }

    private func isArchivedMemberProtected(_ todo: Todo, store: FamilyDataStore) -> Bool {
        archivedMemberProtected(todo, store: store)
    }

    private func archivedMemberProtected(_ todo: Todo, store: FamilyDataStore?) -> Bool {
        guard let store else { return false }
        guard let subjectMemberId = todo.subjectMemberId else { return false }
        return store.members.first { $0.id == subjectMemberId }?.isArchived == true
    }
}
