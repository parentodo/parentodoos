import Foundation

private struct TodoToggleContext: Sendable {
    let familyId: String
    let todoId: String
    let index: Int
    let currentStatus: TodoStatus
    let previousCompletedAt: Date?
    let previousCompletedBy: String?
    let actorMemberId: String
    let previousOccurredOn: String?
    let occurredOn: String?
}

extension FamilyDataStore {
    // MARK: - Mutations

    func toggleTodo(_ id: String, occurredOn: String? = nil) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

        lastError = nil
        guard let actorMemberId = currentActorMemberIdForTodoToggle() else { return }

        let currentStatus = todos[index].status
        let previousCompletedAt = todos[index].completedAt
        let previousCompletedBy = todos[index].completedBy
        let previousOccurredOn = todos[index].occurredOn
        guard isTodoToggleValid(
            familyId: familyId,
            todoId: id,
            currentStatus: currentStatus,
            actorMemberId: actorMemberId
        ) else { return }

        applyTodoToggle(
            at: index,
            from: currentStatus,
            actorMemberId: actorMemberId,
            occurredOn: occurredOn
        )
        persistTodoToggle(
            TodoToggleContext(
                familyId: familyId,
                todoId: id,
                index: index,
                currentStatus: currentStatus,
                previousCompletedAt: previousCompletedAt,
                previousCompletedBy: previousCompletedBy,
                actorMemberId: actorMemberId,
                previousOccurredOn: previousOccurredOn,
                occurredOn: currentStatus == .pending ? occurredOn : nil
            )
        )
    }

    private func currentActorMemberIdForTodoToggle() -> String? {
        do {
            return try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func isTodoToggleValid(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String
    ) -> Bool {
        do {
            try TodoUpdateMutationValidator.validateStatusToggle(
                familyId: familyId,
                todoId: todoId,
                currentStatus: currentStatus,
                actorMemberId: actorMemberId
            )
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func applyTodoToggle(
        at index: Int,
        from currentStatus: TodoStatus,
        actorMemberId: String,
        occurredOn: String?
    ) {
        let newStatus: TodoStatus = currentStatus == .pending ? .done : .pending
        todos[index].status = newStatus
        if newStatus == .done {
            todos[index].completedAt = Date()
            todos[index].completedBy = actorMemberId
            todos[index].occurredOn = occurredOn
        } else {
            todos[index].completedAt = nil
            todos[index].completedBy = nil
            todos[index].occurredOn = nil
        }
    }

    private func persistTodoToggle(_ context: TodoToggleContext) {
        Task {
            do {
                try await todoRepo.toggleTodoStatus(
                    familyId: context.familyId,
                    todoId: context.todoId,
                    currentStatus: context.currentStatus,
                    actorMemberId: context.actorMemberId,
                    occurredOn: context.occurredOn
                )
            } catch {
                todos[context.index].status = context.currentStatus
                todos[context.index].completedAt = context.previousCompletedAt
                todos[context.index].completedBy = context.previousCompletedBy
                todos[context.index].occurredOn = context.previousOccurredOn
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] toggleTodo error: \(error)")
            }
        }
    }
}
