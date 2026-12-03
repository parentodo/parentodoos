import Foundation

private struct TodoToggleContext: Sendable {
    let familyId: String
    let todoId: String
    let rollback: TodoRollbackToken
    let actorMemberId: String
    let occurredOn: String?
}

extension FamilyDataStore {
    // MARK: - Mutations

    /// N9: what a tap on a Home row means, without changing anything. A pending Todo opens the date
    /// sheet; a done Todo either asks for the interval confirmation or is ready to revert.
    enum HomeCompletionIntent: Equatable {
        case recordDate
        case revert
        case confirmRevert(RevertIntervalPrompt)
    }

    func completionIntent(for todoId: String) -> HomeCompletionIntent? {
        guard let todo = todos.first(where: { $0.id == todoId }) else { return nil }
        switch todo.status {
        case .pending:
            return .recordDate
        case .done:
            if let prompt = revertIntervalPrompt(for: todo) { return .confirmRevert(prompt) }
            return .revert
        default:
            return nil
        }
    }

    /// U25: the user accepted the interval warning. Revert only if the Todo is still done.
    func confirmRevertAfterIntervalWarning(todoId: String) {
        performRevert(todoId: todoId)
    }

    /// N9: revert a done Todo. A Todo no longer done is left alone.
    func performRevert(todoId: String) {
        guard todos.first(where: { $0.id == todoId })?.status == .done else { return }
        toggleTodo(todoId)
    }

    /// N9: the completion sheet. Complete only if the Todo is still pending; true means the Todo was
    /// pending and the toggle was attempted (its own guards may still refuse it).
    @discardableResult
    func completePendingTodo(todoId: String, occurredOn: String?) -> Bool {
        guard todos.first(where: { $0.id == todoId })?.status == .pending else { return false }
        toggleTodo(todoId, occurredOn: occurredOn)
        return true
    }

    @discardableResult
    func toggleTodo(_ id: String, occurredOn: String? = nil) -> Task<Void, Never>? {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return nil }

        lastError = nil
        guard requireCommittedCustomTodo(id) else { return nil }
        guard requireMutationReadiness(for: [id]) else { return nil }
        guard let actorMemberId = currentActorMemberIdForTodoToggle() else { return nil }

        let previous = todos[index]
        let currentStatus = previous.status
        guard isTodoToggleValid(
            familyId: familyId,
            todoId: id,
            currentStatus: currentStatus,
            actorMemberId: actorMemberId,
            occurredOn: occurredOn
        ) else { return nil }

        let optimistic = toggledTodo(
            previous,
            from: currentStatus,
            actorMemberId: actorMemberId,
            occurredOn: occurredOn
        )
        return persistTodoToggle(
            TodoToggleContext(
                familyId: familyId,
                todoId: id,
                rollback: applyOptimisticTodoMutation(previous: previous, optimistic: optimistic),
                actorMemberId: actorMemberId,
                occurredOn: currentStatus == .pending ? occurredOn : nil
            )
        )
    }

    private func currentActorMemberIdForTodoToggle() -> String? {
        do {
            return try currentActorMemberId()
        } catch {
            publishMutationFailure(error)
            return nil
        }
    }

    private func isTodoToggleValid(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String,
        occurredOn: String?
    ) -> Bool {
        do {
            try TodoUpdateMutationValidator.validateStatusToggle(
                familyId: familyId,
                todoId: todoId,
                currentStatus: currentStatus,
                actorMemberId: actorMemberId
            )
            if currentStatus == .pending {
                try TodoUpdateMutationValidator.validateOccurredOn(occurredOn, today: clock().isoDateString)
            }
            return true
        } catch {
            publishMutationFailure(error)
            return false
        }
    }

    private func toggledTodo(
        _ previous: Todo,
        from currentStatus: TodoStatus,
        actorMemberId: String,
        occurredOn: String?
    ) -> Todo {
        var todo = previous
        todo.status = currentStatus == .pending ? .done : .pending
        todo.completedAt = todo.status == .done ? Date() : nil
        todo.completedBy = todo.status == .done ? actorMemberId : nil
        todo.occurredOn = todo.status == .done ? occurredOn : nil
        return todo
    }

    private func persistTodoToggle(_ context: TodoToggleContext) -> Task<Void, Never> {
        Task {
            guard mutationContext == context.rollback.context else { return }
            do {
                try await todoRepo.toggleTodoStatus(
                    familyId: context.familyId,
                    todoId: context.todoId,
                    currentStatus: context.rollback.previous.status,
                    actorMemberId: context.actorMemberId,
                    occurredOn: context.occurredOn
                )
                finishTodoMutation(context.rollback)
            } catch {
                failTodoMutation(context.rollback, error: error)
                CrashLogger.debugLog("[FamilyDataStore] toggleTodo error: \(error)")
            }
        }
    }
}
