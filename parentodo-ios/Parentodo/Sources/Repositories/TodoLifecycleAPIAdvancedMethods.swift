import Foundation

@MainActor
extension TodoLifecycleAPIClientRepository {
    func shiftChain(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws {
        let request = TodoLifecycleChainShiftRequest(
            targetTodoID: targetTodoId,
            affectedTodoIDs: affectedTodoIds,
            offset: offset,
            expectedUpdatedAtByTodoID: expectedUpdatedAtByTodoId
        )
        _ = try await shiftChainResult(request, context: .new(familyID: familyId))
    }

    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt] {
        let request = TodoLifecycleChainShiftRequest(
            targetTodoID: targetTodoId,
            affectedTodoIDs: affectedTodoIds,
            offset: offset,
            expectedUpdatedAtByTodoID: expectedUpdatedAtByTodoId
        )
        return try await shiftChainCommitted(
            request,
            context: .new(familyID: familyId)
        )
    }

    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws -> [Todo] {
        let payload = TodoCustomTodoCreatePayload(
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
        let receipt = try await createCustomTodoReceipt(
            payload,
            context: .new(familyID: familyId)
        )
        return receipt.todos
    }
}
