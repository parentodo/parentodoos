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
        if ownsResult {
            lastError = error.localizedDescription
            mutationError = error.localizedDescription
        }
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
