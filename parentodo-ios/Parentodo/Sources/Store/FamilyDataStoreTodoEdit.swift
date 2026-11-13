import Foundation

extension FamilyDataStore {
    @discardableResult
    func updateTodoDetails(
        _ id: String,
        title: String,
        memo: String?,
        window: TodoDetailsWindow? = nil,
        subject: TodoDetailsSubject? = nil
    ) -> Task<Void, Never>? {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else {
            lastError = Self.todoUnavailableMessage
            return nil
        }

        lastError = nil
        guard requireCommittedCustomTodo(id), requireMutationReadiness(for: [id]) else { return nil }
        guard let actorMemberId = editableActorMemberId() else { return nil }

        let previous = todos[index]
        guard previous.guideId == nil else {
            publishMutationFailure("Only Todos you created can be edited.")
            return nil
        }

        var optimistic = previous
        optimistic.title = title
        optimistic.memo = memo
        applyOptimisticWindow(window, to: &optimistic)
        return persistTodoDetails(
            TodoDetailsEdit(
                familyId: familyId,
                todoId: id,
                title: title,
                memo: memo,
                window: window,
                subject: subject,
                actorMemberId: actorMemberId
            ),
            rollback: applyOptimisticTodoMutation(previous: previous, optimistic: optimistic)
        )
    }

    private func editableActorMemberId() -> String? {
        do {
            return try currentActorMemberId()
        } catch {
            publishMutationFailure(error)
            return nil
        }
    }

    private func applyOptimisticWindow(_ window: TodoDetailsWindow?, to todo: inout Todo) {
        guard let window else { return }
        todo.windowStart = window.start
        todo.windowEnd = window.end
        todo.precision = window.precision
        todo.shiftIntent = .pinned(start: window.start, end: window.end, precision: window.precision)
        if window.precision != .day {
            todo.dueAt = nil
        }
    }

    private func persistTodoDetails(
        _ edit: TodoDetailsEdit,
        rollback: TodoRollbackToken
    ) -> Task<Void, Never> {
        Task {
            guard mutationContext == rollback.context else { return }
            do {
                try await todoRepo.updateCustomTodoDetails(edit)
                finishTodoMutation(rollback)
            } catch {
                failTodoMutation(rollback, error: error)
                CrashLogger.debugLog("[FamilyDataStore] updateTodoDetails error: \(error)")
            }
        }
    }
}
