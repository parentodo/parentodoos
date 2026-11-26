import Foundation
import Testing
import FirebaseFirestore
@testable import Parentodo

/// D7 on the drain (review sync-d-d7, model switch LC5e). An inactive parent's queued shift gets permission-denied
/// from the server, and the Rules deny that parent the write of the rejection to its op doc. Before LC5e the drain
/// kept the op queued and re-sent it on every retry; now the device ends it locally once, the drain moves on and no
/// retry is armed, and Home has one alert to show.
@Suite("Sync defect D7 on the drain", .serialized) @MainActor
struct SyncDefectD7DrainTests {
    @Test("D7 an inactive parent's terminal op ends on the device after one send, with no retry loop")
    func inactiveParentOpEndsOnDevice() async throws {
        let api = PermissionDeniedServer()
        let storage = FakeTodoSyncStorage()
        let log = LocallyEndedOperationLog(defaults: try #require(UserDefaults(suiteName: "d7-\(UUID().uuidString)")))
        let repo = TodoRepository(serverMutationAPI: api)
        repo.operationActorUIDProvider = { "user-1" }
        repo.syncStorage = storage
        repo.locallyEndedOperations = log
        // The Rules refuse an inactive parent's update of its op doc.
        storage.transactionHook = { kind in
            if case .failure = kind {
                throw NSError(domain: FirestoreErrorDomain, code: FirestoreErrorCode.permissionDenied.rawValue)
            }
        }
        let operation = Self.queuedShift()
        try repo.enqueue(operation)

        await repo.drainOperations(familyId: "family-1")

        #expect(api.applyCount == 1)
        #expect(log.contains(familyId: "family-1", operationId: operation.id))
        #expect(log.pendingAlert(familyId: "family-1")?.code == TodoMutationErrorCode.permissionDenied.rawValue)
        #expect(repo.operationDrainRetryAttempts["family-1"] == nil, "no retry is armed for an op the device ended")

        await repo.drainOperations(familyId: "family-1")

        #expect(api.applyCount == 1, "the ended op is not sent again")
    }

    @Test("D7 the ended op's alert reads as a permission refusal and shows once")
    func endedOpAlertShowsOnce() throws {
        let log = LocallyEndedOperationLog(defaults: try #require(UserDefaults(suiteName: "d7-\(UUID().uuidString)")))
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.locallyEndedOperations = log
        store.familyId = "family-1"
        log.record(LocallyEndedOperation(
            familyId: "family-1", operationId: "op-1", kind: TodoMutationKind.scheduleShift.rawValue,
            code: TodoMutationErrorCode.permissionDenied.rawValue, alerted: false
        ))

        #expect(store.locallyEndedAlertMessage == AppStrings.family(
            "store.todo.error.permission_denied", defaultValue: "The Todo was not saved because permission was denied."
        ))
        store.dismissLocallyEndedAlert()
        #expect(store.locallyEndedAlertMessage == nil, "the alert shows once")
        #expect(log.contains(familyId: "family-1", operationId: "op-1"), "the op stays ended after the alert")
    }

    private static func queuedShift() -> TodoMutationOperation {
        let revision = Date(timeIntervalSince1970: 1_704_067_200)
        return TodoMutationOperation(
            familyId: "family-1",
            actorUID: "user-1",
            payload: .scheduleShift(TodoScheduleShiftPayload(
                targetTodoId: "t1", offset: DateComponents(day: 1), affectedTodoIds: ["t1"],
                actorMemberId: "parent-1", expectedUpdatedAtByTodoId: ["t1": revision]
            ))
        )
    }
}

@MainActor
private final class PermissionDeniedServer: TodoServerMutationAPI, @unchecked Sendable {
    var applyCount = 0
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        applyCount += 1
        throw TodoLifecycleAPIError.permissionDenied
    }
}
