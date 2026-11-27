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

    // Review r1 of sync-d-d7: the device ends an op itself only on a definite sign that its parent left or was
    // deactivated, a callable's permission-denied with details.reason not_family_member or not_active_parent.
    // Any other permission-denied stays on the drain path, which writes the rejection an active parent may write.

    @Test("D7 r1 an active parent's archive the Rules deny is not ended on the device; the next drain rejects it")
    func activeParentRulesDenialStaysOnDrainPath() async throws {
        let storage = FakeTodoSyncStorage()
        let log = LocallyEndedOperationLog(defaults: try #require(UserDefaults(suiteName: "d7-\(UUID().uuidString)")))
        let repo = TodoRepository()
        repo.operationActorUIDProvider = { "user-1" }
        repo.syncStorage = storage
        repo.locallyEndedOperations = log
        let todo = TodoSyncDocumentPath.family("family-1").collection("todos").document("t1")
        storage.server.documents[todo.path] = ["status": "pending", "updated_at": Timestamp(date: Self.revision)]
        // The Rules refuse the archive write itself (validClientArchiveUpdate's clock band, firestore.rules:434-454)
        // and accept this active parent's rejection of its own op doc.
        storage.transactionHook = { kind in
            if case .clientLifecycle = kind {
                throw NSError(domain: FirestoreErrorDomain, code: FirestoreErrorCode.permissionDenied.rawValue)
            }
        }

        await #expect(throws: (any Error).self) {
            try await repo.archiveTodo(familyId: "family-1", todoId: "t1", actorMemberId: "parent-1")
        }
        let operationId = try #require(storage.pendingWritePaths.first?.path.split(separator: "/").last.map(String.init))
        #expect(!log.contains(familyId: "family-1", operationId: operationId), "a Rules denial is no sign the parent left")

        storage.flushPendingWrites()
        await repo.drainOperations(familyId: "family-1")

        let doc = TodoSyncDocumentPath.family("family-1").collection("operations").document(operationId)
        #expect(storage.server.documents[doc.path]?["state"] as? String == "rejected", "the drain writes the rejection")
        #expect(!log.contains(familyId: "family-1", operationId: operationId))
    }

    @Test("D7 r1 a callable's permission-denied ends the op on the device only for a membership reason",
          arguments: [("not_family_member", true), ("not_active_parent", true), ("actor_member_mismatch", false)])
    func directPathEndsOnlyOnMembershipReason(reason: String, ends: Bool) async throws {
        let api = ReplyServer(status: 403, body: """
            {"error":{"status":"PERMISSION_DENIED","message":"\(reason)","details":{"reason":"\(reason)"}}}
            """)
        let storage = FakeTodoSyncStorage()
        let log = LocallyEndedOperationLog(defaults: try #require(UserDefaults(suiteName: "d7-\(UUID().uuidString)")))
        let repo = TodoRepository(serverMutationAPI: api)
        repo.operationActorUIDProvider = { "user-1" }
        repo.syncStorage = storage
        repo.locallyEndedOperations = log
        let operation = Self.queuedShift()

        await #expect(throws: (any Error).self) { _ = try await repo.enqueueAndReplay(operation) }

        #expect(log.contains(familyId: "family-1", operationId: operation.id) == ends, "\(reason)")
    }

    // D7 r1 (lead call): commitChainShift refuses a shift whose op doc is already rejected with failed-precondition
    // operation_terminal. The device takes that as final for the op: no retry, and no error for the user, because
    // the rejection already had its own report.
    static let terminalReply = """
        {"error":{"status":"FAILED_PRECONDITION","message":"operation_terminal","details":{"reason":"operation_terminal"}}}
        """

    @Test("D7 r1 the drain takes operation_terminal as final: no retry and no ledger entry")
    func operationTerminalIsFinalOnTheDrain() async throws {
        let api = ReplyServer(status: 400, body: Self.terminalReply)
        let storage = FakeTodoSyncStorage()
        let log = LocallyEndedOperationLog(defaults: try #require(UserDefaults(suiteName: "d7-\(UUID().uuidString)")))
        let repo = TodoRepository(serverMutationAPI: api)
        repo.operationActorUIDProvider = { "user-1" }
        repo.syncStorage = storage
        repo.locallyEndedOperations = log
        let operation = Self.queuedShift()
        try repo.enqueue(operation)

        await repo.drainOperations(familyId: "family-1")

        #expect(repo.operationDrainRetryAttempts["family-1"] == nil, "no retry is armed")
        #expect(!log.contains(familyId: "family-1", operationId: operation.id))
    }

    // D7 r2 F3: the last parent's departure deletes the family. A callable whose resolveAuthContext straddles that
    // commit answers not-found with details.reason family_not_found (functions/test/deleted-family-callables.test.js).
    // It is the same event that otherwise answers not_family_member, so the device ends the op the same way.

    static func reply(status: String, reason: String?) -> String {
        let details = reason.map { #","details":{"reason":"\#($0)"}"# } ?? ""
        return #"{"error":{"status":"\#(status)","message":"\#(reason ?? "refused")"\#(details)}}"#
    }

    @Test("D7 r2 a membership end is read from details.reason, whatever the status", arguments: [
        (403, "PERMISSION_DENIED", "not_family_member", TodoLifecycleAPIError.membershipEnded),
        (404, "NOT_FOUND", "family_not_found", .membershipEnded),
        (404, "NOT_FOUND", nil, .notFound),
        (403, "PERMISSION_DENIED", "actor_member_mismatch", .permissionDenied),
        (401, "UNAUTHENTICATED", "not_family_member", .unauthenticated)
    ] as [(Int, String, String?, TodoLifecycleAPIError)])
    func membershipEndIsReadFromTheReason(
        http: Int, status: String, reason: String?, expected: TodoLifecycleAPIError
    ) {
        let body = Self.reply(status: status, reason: reason)
        #expect(TodoLifecycleErrorClassifier.classify(data: Data(body.utf8), status: http) == expected)
    }

    @Test("D7 r2 the drain ends an op on family_not_found as a membership end: one send, no retry")
    func familyNotFoundEndsTheOpOnTheDrain() async throws {
        let api = ReplyServer(status: 404, body: Self.reply(status: "NOT_FOUND", reason: "family_not_found"))
        let storage = FakeTodoSyncStorage()
        let log = LocallyEndedOperationLog(defaults: try #require(UserDefaults(suiteName: "d7-\(UUID().uuidString)")))
        let repo = TodoRepository(serverMutationAPI: api)
        repo.operationActorUIDProvider = { "user-1" }
        repo.syncStorage = storage
        repo.locallyEndedOperations = log
        // The Rules refuse the rejection write: nobody is an active parent of a deleted family.
        storage.transactionHook = { kind in
            if case .failure = kind {
                throw NSError(domain: FirestoreErrorDomain, code: FirestoreErrorCode.permissionDenied.rawValue)
            }
        }
        let operation = Self.queuedShift()
        try repo.enqueue(operation)

        await repo.drainOperations(familyId: "family-1")

        #expect(api.applyCount == 1)
        #expect(log.pendingAlert(familyId: "family-1")?.operationId == operation.id)
        #expect(log.pendingAlert(familyId: "family-1")?.code == TodoMutationErrorCode.permissionDenied.rawValue)
        #expect(repo.operationDrainRetryAttempts["family-1"] == nil, "no retry is armed")

        await repo.drainOperations(familyId: "family-1")

        #expect(api.applyCount == 1, "the ended op is not sent again")
    }

    @Test("D7 r2 the direct path ends an op on family_not_found, and the drain does not send it again")
    func familyNotFoundEndsTheOpOnTheDirectPath() async throws {
        let api = ReplyServer(status: 404, body: Self.reply(status: "NOT_FOUND", reason: "family_not_found"))
        let log = LocallyEndedOperationLog(defaults: try #require(UserDefaults(suiteName: "d7-\(UUID().uuidString)")))
        let repo = TodoRepository(serverMutationAPI: api)
        repo.operationActorUIDProvider = { "user-1" }
        repo.syncStorage = FakeTodoSyncStorage()
        repo.locallyEndedOperations = log
        let operation = Self.queuedShift()

        await #expect(throws: TodoLifecycleAPIError.membershipEnded) { _ = try await repo.enqueueAndReplay(operation) }

        #expect(log.contains(familyId: "family-1", operationId: operation.id))
        #expect(log.pendingAlert(familyId: "family-1") == nil, "the caller showed the error, so Home has no second alert")

        await repo.drainOperations(familyId: "family-1")

        #expect(api.applyCount == 1, "the ended op is not sent again")
    }

    private static let revision = Date(timeIntervalSince1970: 1_704_067_200)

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

/// A callable that answers every call with one HTTP reply, classified as the real API client does.
@MainActor
private final class ReplyServer: TodoServerMutationAPI, @unchecked Sendable {
    let status: Int
    let body: String
    var applyCount = 0
    init(status: Int, body: String) {
        self.status = status
        self.body = body
    }
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        applyCount += 1
        throw TodoLifecycleErrorClassifier.classify(data: Data(body.utf8), status: status)
    }
}
