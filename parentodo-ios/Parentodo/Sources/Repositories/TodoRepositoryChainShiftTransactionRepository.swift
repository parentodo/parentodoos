import Foundation

@MainActor
extension TodoRepository {
    func shiftTodosWithChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [Todo] {
        try validateActorMemberId(actorMemberId)
        try ScheduleShiftService.validateShiftOffset(offset)

        let normalizedTodoIds = Array(Set(affectedTodoIds + [targetTodoId])).sorted()
        guard !normalizedTodoIds.isEmpty, normalizedTodoIds.contains(targetTodoId) else {
            throw TodoLifecycleAPIError.invalidRequest("Incomplete chain scope")
        }
        let expectedIds = Set(expectedUpdatedAtByTodoId.keys)
        guard expectedIds == Set(normalizedTodoIds),
              expectedUpdatedAtByTodoId.count == normalizedTodoIds.count else {
            throw TodoLifecycleAPIError.invalidRequest("Incomplete chain revisions")
        }
        let payload = TodoScheduleShiftPayload(
            offset: offset,
            affectedTodoIds: normalizedTodoIds,
            actorMemberId: actorMemberId,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
        )
        guard let targetRevision = payload.expectedUpdatedAtByTodoId[targetTodoId] else {
            throw TodoLifecycleAPIError.invalidRequest("Missing target revision")
        }
        let operation = TodoMutationOperation(
            familyId: familyId,
            todoId: targetTodoId,
            sequence: 0,
            payload: .scheduleShift(payload),
            expectedUpdatedAt: targetRevision
        )
        guard operation.isValidForPersistence else {
            throw TodoLifecycleAPIError.invalidRequest("Invalid chain shift operation")
        }
        guard let lifecycleAPI else {
            throw TodoLifecycleAPIError.network("Lifecycle API unavailable")
        }

        let receipts = try await lifecycleAPI.shiftChainCommitted(
            familyId: familyId,
            targetTodoId: targetTodoId,
            affectedTodoIds: payload.affectedTodoIds,
            offset: payload.offset,
            expectedUpdatedAtByTodoId: payload.expectedUpdatedAtByTodoId
        )
        let committed = receipts.flatMap(\.todos)
        guard Set(committed.map(\.id)) == Set(normalizedTodoIds),
              committed.count == normalizedTodoIds.count else {
            throw TodoLifecycleAPIError.schema("Incomplete committed Todo snapshots")
        }
        return committed
    }
}
