import Foundation

extension TodoRepository {
    /// Create custom todos through the server-authoritative lifecycle callable.
    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws {
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId,
            title: request.title,
            memberIds: request.memberIds,
            subjectKind: request.subjectKind,
            guideId: request.guideId,
            windowStart: request.windowStart,
            windowEnd: request.windowEnd,
            precision: request.precision,
            actorMemberId: request.actorMemberId
        )
        guard let lifecycleAPI else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        _ = try await lifecycleAPI.createCustomTodos(familyId: familyId, request: request)
    }
}
