import Foundation

enum TodoListenerProjection: Sendable, Equatable {
    case todos
    case guideSubscriptions
}

enum TodoListenerEvent: Sendable {
    case failed(projection: TodoListenerProjection, message: String)
    case recovered(projection: TodoListenerProjection)
}

/// Bridge for existing lifecycle endpoints. Each endpoint must treat an
/// operation ID as its idempotency key before it is used for a non-Guide drain.
@MainActor
protocol TodoServerMutationAPI: Sendable {
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult
}

@MainActor
extension TodoRepositoryProtocol {
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String
    ) async throws {
        try await toggleTodoStatus(
            familyId: familyId,
            todoId: todoId,
            currentStatus: currentStatus,
            actorMemberId: actorMemberId,
            occurredOn: nil
        )
    }
}
