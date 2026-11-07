import Foundation

extension TodoRepository {
    /// Persist custom Todo intent before requesting the server-authoritative write.
    ///
    /// The operation goes into Firestore's local cache and the drain runs behind the caller, so the
    /// create sheet closes on the tap instead of on two server commits. A server rejection removes
    /// the operation from the store's projection and reports the failure, which is the same
    /// rollback path the rest of the offline queue uses.
    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws {
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId,
            request: request
        )
        guard lifecycleAPI != nil || serverMutationAPI != nil else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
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
        try enqueue(operation)
        // Tests that capture the operation through `operationEnqueueOverride` own delivery; the
        // queue they describe was never written, so draining it would read an empty cache.
        guard operationEnqueueOverride == nil else { return }
        Task { [weak self] in await self?.drainOperations(familyId: familyId) }
    }
}
