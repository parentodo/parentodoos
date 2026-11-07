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
}
