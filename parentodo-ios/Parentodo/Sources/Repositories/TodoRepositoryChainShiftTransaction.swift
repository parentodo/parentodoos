import Foundation
import FirebaseFirestore

@MainActor
extension TodoRepository {
    func shiftTodosWithChainCommitted(
        familyId: String,
        payload: TodoScheduleShiftPayload
    ) async throws -> [Todo] {
        try validateActorMemberId(payload.actorMemberId)
        try ScheduleShiftService.validateShiftOffset(payload.offset)

        let normalizedTodoIds = Array(Set(payload.affectedTodoIds + [payload.targetTodoId])).sorted()
        guard !normalizedTodoIds.isEmpty, normalizedTodoIds.contains(payload.targetTodoId) else {
            throw TodoLifecycleAPIError.invalidRequest("Incomplete chain scope")
        }
        let expectedIds = Set(payload.expectedUpdatedAtByTodoId.keys)
        guard expectedIds == Set(normalizedTodoIds),
              payload.expectedUpdatedAtByTodoId.count == normalizedTodoIds.count else {
            throw TodoLifecycleAPIError.invalidRequest("Incomplete chain revisions")
        }
        let normalizedPayload = TodoScheduleShiftPayload(
            targetTodoId: payload.targetTodoId,
            offset: payload.offset,
            affectedTodoIds: normalizedTodoIds,
            actorMemberId: payload.actorMemberId,
            expectedUpdatedAtByTodoId: payload.expectedUpdatedAtByTodoId,
            mode: payload.mode
        )
        let operation = TodoMutationOperation(
            familyId: familyId,
            actorUID: try requiredOperationActorUID(),
            payload: .scheduleShift(normalizedPayload),
            createdAt: clock()
        )
        let result = try await enqueueAndReplay(operation)
        guard Set(result.todos.map(\.id)) == Set(normalizedTodoIds) else {
            throw TodoLifecycleAPIError.schema("Incomplete committed Todo snapshots")
        }
        return result.todos.sorted { $0.id < $1.id }
    }
}
