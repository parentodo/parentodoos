import Foundation

extension FamilyDataStore {
    @discardableResult
    func updateTodoDetails(_ id: String, title: String, memo: String?) -> Task<Void, Never>? {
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
        return persistTodoDetails(
            familyId: familyId,
            title: title,
            memo: memo,
            actorMemberId: actorMemberId,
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

    private func persistTodoDetails(
        familyId: String,
        title: String,
        memo: String?,
        actorMemberId: String,
        rollback: TodoRollbackToken
    ) -> Task<Void, Never> {
        Task {
            guard mutationContext == rollback.context else { return }
            do {
                try await todoRepo.updateCustomTodoDetails(
                    familyId: familyId,
                    todoId: rollback.todoId,
                    title: title,
                    memo: memo,
                    actorMemberId: actorMemberId
                )
                finishTodoMutation(rollback)
            } catch {
                failTodoMutation(rollback, error: error)
                CrashLogger.debugLog("[FamilyDataStore] updateTodoDetails error: \(error)")
            }
        }
    }
}
