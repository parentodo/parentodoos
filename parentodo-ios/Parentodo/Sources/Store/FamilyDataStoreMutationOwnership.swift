import Foundation

struct FamilyMutationContext: Equatable, Sendable {
    let familyId: String?
    let userId: String?
    let generation: Int
}

struct TodoRollbackToken: Sendable {
    let context: FamilyMutationContext
    let revision: UUID
    let previous: Todo
    let optimistic: Todo

    var todoId: String { previous.id }
}

struct TodoMutationStep: Sendable {
    let token: TodoRollbackToken
    var failed = false
}

extension FamilyDataStore {
    var mutationContext: FamilyMutationContext {
        FamilyMutationContext(
            familyId: familyId,
            userId: currentUserId,
            generation: familyContextGeneration
        )
    }

    func invalidateTodoMutationOwners(previous: [Todo], current: [Todo]) {
        for id in todoMutationOwners.keys
        where previous.first(where: { $0.id == id }) != current.first(where: { $0.id == id }) {
            todoMutationOwners.removeValue(forKey: id)
        }
    }

    func applyOptimisticTodoMutation(previous: Todo, optimistic: Todo) -> TodoRollbackToken {
        let token = TodoRollbackToken(
            context: mutationContext, revision: UUID(), previous: previous, optimistic: optimistic
        )
        var lineage = todoMutationOwners[previous.id, default: []]
        lineage.append(TodoMutationStep(token: token))
        if let index = todos.firstIndex(where: { $0.id == previous.id }) {
            todos[index] = optimistic
        }
        todoMutationOwners[previous.id] = lineage
        todoMutationResultOwners[previous.id] = token.revision
        return token
    }

    /// The operations listener refreshes `todos` from authoritative rows, which do not
    /// carry a queued status toggle. Re-apply the last optimistic step so the row the
    /// user just tapped does not flip back before the server commit lands.
    func reapplyOptimisticTodoMutations(_ rows: inout [Todo]) {
        for (todoId, lineage) in todoMutationOwners {
            guard let step = lineage.last(where: { !$0.failed }),
                  let index = rows.firstIndex(where: { $0.id == todoId }),
                  rows[index] == step.token.previous else { continue }
            rows[index] = step.token.optimistic
        }
    }

    /// One published channel for a failed user mutation, so a rolled-back row and a
    /// rejected lifecycle action both reach the Home alert.
    func publishMutationFailure(_ error: Error) {
        lastError = error.localizedDescription
        mutationError = error.localizedDescription
    }

    func publishMutationFailure(_ message: String) {
        lastError = message
        mutationError = message
    }

    func ownsTodoMutation(_ token: TodoRollbackToken) -> Bool {
        mutationContext == token.context && todoMutationOwners[token.todoId]?.last?.token.revision == token.revision
    }

    func ownsTodoMutationResult(_ token: TodoRollbackToken) -> Bool {
        mutationContext == token.context && todoMutationResultOwners[token.todoId] == token.revision
    }

    func finishTodoMutation(_ token: TodoRollbackToken) {
        if mutationContext == token.context,
           let index = todoMutationOwners[token.todoId]?.firstIndex(where: { $0.token.revision == token.revision }) {
            // A successful successor is a rollback boundary for every older request.
            todoMutationOwners[token.todoId]?.removeFirst(index + 1)
            if todoMutationOwners[token.todoId]?.isEmpty == true {
                todoMutationOwners.removeValue(forKey: token.todoId)
            }
        }
        if ownsTodoMutationResult(token) { todoMutationResultOwners.removeValue(forKey: token.todoId) }
    }

    func failTodoMutation(_ token: TodoRollbackToken, error: Error) {
        let ownsResult = ownsTodoMutationResult(token)
        rollbackTodoMutation(token)
        // D7 r1: operation_terminal means the op was already rejected, and that rejection had its own report.
        if ownsResult, (error as? TodoLifecycleAPIError) != .operationTerminal { publishMutationFailure(error) }
        if ownsTodoMutationResult(token) { todoMutationResultOwners.removeValue(forKey: token.todoId) }
    }

    @discardableResult
    func rollbackTodoMutation(_ token: TodoRollbackToken) -> Bool {
        guard mutationContext == token.context,
              var lineage = todoMutationOwners[token.todoId],
              let stepIndex = lineage.firstIndex(where: { $0.token.revision == token.revision }),
              let index = todos.firstIndex(where: { $0.id == token.todoId }),
              todos[index] == lineage.last?.token.optimistic else { return false }
        lineage[stepIndex].failed = true
        var previous: Todo?
        while lineage.last?.failed == true {
            previous = lineage.removeLast().token.previous
        }
        if let previous { todos[index] = previous }
        if lineage.isEmpty {
            todoMutationOwners.removeValue(forKey: token.todoId)
        } else {
            todoMutationOwners[token.todoId] = lineage
        }
        return previous != nil
    }
}
