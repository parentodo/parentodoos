import Foundation
import FirebaseFirestore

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
            targetTodoId: targetTodoId,
            offset: offset,
            affectedTodoIds: normalizedTodoIds,
            actorMemberId: actorMemberId,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
        )
        let operation = TodoMutationOperation(
            familyId: familyId,
            actorUID: try requiredOperationActorUID(),
            payload: .scheduleShift(payload)
        )
        let result = try await enqueueAndReplay(operation)
        guard Set(result.todos.map(\.id)) == Set(normalizedTodoIds) else {
            throw TodoLifecycleAPIError.schema("Incomplete committed Todo snapshots")
        }
        return result.todos.sorted { $0.id < $1.id }
    }
}
