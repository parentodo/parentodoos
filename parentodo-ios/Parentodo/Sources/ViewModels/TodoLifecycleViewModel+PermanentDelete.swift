extension TodoLifecycleViewModel {
    func permanentDeleteState(
        for todo: Todo,
        store: FamilyDataStore
    ) -> PermanentDeleteUIState {
        switch transitionService.purgeConfirmationState(
            todo: todo,
            now: nowProvider(),
            archivedMemberProtected: isArchivedMemberProtected(todo, store: store)
        ) {
        case .requiresConfirmation:
            .requiresConfirmation
        case let .requiresUndoWindow(pendingPurgeAt):
            .requiresUndoWindow(pendingPurgeAt)
        case let .unavailable(message):
            .unavailable(message)
        }
    }

    func requestPermanentDeleteConfirmation(
        for todo: Todo,
        store: FamilyDataStore
    ) {
        errorMessage = nil
        switch permanentDeleteState(for: todo, store: store) {
        case .requiresConfirmation:
            pendingPermanentDeleteTodo = todo
        case .requiresUndoWindow:
            errorMessage = AppStrings.localized(
                "home.lifecycle.permanent_delete_undo_window",
                defaultValue: "Permanent delete is available after the undo window ends."
            )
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
            errorMessage = AppStrings.localized(
                "home.lifecycle.permanent_delete_undo_window",
                defaultValue: "Permanent delete is available after the undo window ends."
            )
            pendingPermanentDeleteTodo = nil
        case let .unavailable(message):
            errorMessage = message
            pendingPermanentDeleteTodo = nil
        }
    }
}
