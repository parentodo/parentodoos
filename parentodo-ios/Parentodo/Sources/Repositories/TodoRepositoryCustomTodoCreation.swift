import Foundation

extension TodoRepository {
    /// Persist custom Todo intent before requesting the server-authoritative write.
    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws {
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId,
            request: request
        )
        let operation = TodoMutationOperation(
            familyId: familyId,
            actorUID: try requiredOperationActorUID(),
            payload: .customTodoCreate(
                TodoCustomTodoCreatePayload(
                    title: request.title,
                    memberIds: request.memberIds,
                    subjectKind: request.subjectKind,
                    guideId: request.guideId,
                    windowStart: request.windowStart,
                    windowEnd: request.windowEnd,
                    precision: request.precision,
                    dueAt: request.dueAt,
                    actorMemberId: request.actorMemberId,
                    selection: request.selection,
                    today: request.today,
                    firstWeekday: request.firstWeekday
                )
            )
        )
        _ = try await enqueueAndReplay(operation)
    }
}
