import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

// Defect pins of the M-SYNC design (design-msync-v2.md, section 10) that need the Firestore emulator. Each test
// asserts what the code does TODAY and names the defect and the decided rule that will change it. The fix commit for
// that rule replaces the pin with the decided assertion; until then a failing pin means the behavior changed without
// that fix. The unit pins (D5, D7 Swift half, D8) are in SyncDefectPinTests.swift; one basename per target.
@Suite("Sync defect pins (emulator)", .serialized, .tags(.integration), .todoCreatorScan)
struct SyncDefectPinIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else { throw SyncDefectPinEmulatorSkip() }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("D2 direct-send refusal keeps the op queued and the drain sends it again")
    @MainActor func d2DirectSendRefusalKeepsTheOpQueued() async throws {
        // Pin for D2 (SY-01, owner decision Q-D). The direct replay of enqueueAndReplay rethrows a terminal refusal
        // without writing it to the op doc (only the drain calls persistOperationFailure), so the op stays queued
        // and the next drain sends the same op again. Fails when the one send records rejected and no second call
        // happens.
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "sync-pin-d2")
        defer { fixture.signOut() }
        try await seedShiftTarget(fixture, "d2-target")
        let api = PinServerMutationAPI()
        api.error = .stale
        let repo = pinRepository(api, fixture)

        await #expect(throws: TodoLifecycleAPIError.stale) {
            _ = try await repo.shiftTodosWithChainCommitted(
                familyId: fixture.familyId, payload: shiftPayload(fixture, "d2-target")
            )
        }
        let id = try #require(api.appliedOperationIDs.first)
        try await waitForPendingWrites()
        #expect(try await operationState(fixture, id) == TodoMutationState.queued.rawValue)

        await repo.drainOperations(familyId: fixture.familyId)

        #expect(api.appliedOperationIDs == [id, id])
        #expect(try await operationState(fixture, id) == TodoMutationState.rejected.rawValue)
    }

    @Test("D3 a drain re-sends an op whose direct replay is in flight")
    @MainActor func d3DrainResendsAnOpWhoseDirectReplayIsInFlight() async throws {
        // Pin for D3 (SY-01, owner decision Q-D). The direct replay is its own in-flight slot: the drain does not
        // know about it, so a drain started meanwhile applies the same op id a second time while the first call is
        // still held. Fails when only the drain sends (one call).
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "sync-pin-d3")
        defer { fixture.signOut() }
        try await seedShiftTarget(fixture, "d3-target")
        let api = PinServerMutationAPI()
        let gate = PinGate()
        api.holdFirstCall = gate
        let repo = pinRepository(api, fixture)

        let direct = Task { @MainActor in
            try await repo.shiftTodosWithChainCommitted(
                familyId: fixture.familyId, payload: shiftPayload(fixture, "d3-target")
            )
        }
        await gate.waitUntilStarted()
        let id = try #require(api.appliedOperationIDs.first)
        try await waitForPendingWrites()

        await repo.drainOperations(familyId: fixture.familyId)

        #expect(api.appliedOperationIDs == [id, id], "the same op id is applied twice while the first call is held")
        #expect(gate.isHeld)
        gate.finish()
        let committed = try await direct.value
        #expect(committed.map(\.id) == ["d3-target"])
        #expect(try await operationState(fixture, id) == TodoMutationState.acknowledged.rawValue)
    }

    @Test("D4 ack transaction on an unsynced op doc reports confirmed")
    @MainActor func d4AckOnAnUnsyncedOpDocReportsConfirmed() async throws {
        // Pin for D4 (lead call LC-S2). The ack transaction finds no op doc, writes nothing and returns nil, which
        // counts as confirmed: the call returns the committed rows, no retry is armed, and the op doc never exists.
        // Fails when a missing op doc is retryable (TodoMutationQueuedForRetry, or with Q-F a kept optimistic row
        // and an armed retry). The sync storage fake keeps the op-doc write in the device's pending-write queue, so
        // the server has no op doc when the real ack transaction body runs.
        let familyId = "sync-pin-d4-family"
        let api = PinServerMutationAPI()
        let storage = FakeTodoSyncStorage()
        let repo = TodoRepository(serverMutationAPI: api)
        repo.operationActorUIDProvider = { "sync-pin-d4-uid" }
        repo.operationDrainRetryWait = { _ in throw CancellationError() }
        repo.syncStorage = storage

        let committed = try await repo.shiftTodosWithChainCommitted(
            familyId: familyId,
            payload: TodoScheduleShiftPayload(
                targetTodoId: "d4-target", offset: DateComponents(day: 1), affectedTodoIds: ["d4-target"],
                actorMemberId: "sync-pin-d4-parent",
                expectedUpdatedAtByTodoId: ["d4-target": Date(timeIntervalSince1970: 1_700_000_000)]
            )
        )

        let operationPath = try #require(storage.pendingWritePaths.first)
        let id = operationPath.documentID
        #expect(committed.map(\.id) == ["d4-target"])
        #expect(api.appliedOperationIDs == [id])
        #expect(storage.transactions == [.acknowledgement(operationId: id)])
        #expect(repo.operationDrainRetries[familyId] == nil, "no retry is armed")
        #expect(!repo.operationDrainFamilies.contains(repo.pendingOperationDrainKey(familyId: familyId)))
        #expect(storage.server.documents[operationPath.path] == nil,
                "the op doc never reached the server, yet the op counted as confirmed")
    }

    @Test("D6 a Complete re-drained after a deferred ack completes again")
    @MainActor func d6CompleteRedrainedAfterADeferredAckCompletesAgain() async throws {
        // Pin for D6 (SY-03, owner decision Q-A on client transactions). The Complete's client transaction and its
        // ack are two transactions. When the ack is deferred the op stays queued, the other parent's Revert lands,
        // and the retry drain runs the Complete again: t2 ends done and the op acknowledged. Fails when the op is
        // acknowledged in the Complete's own transaction, so the re-drain writes nothing and t2 stays pending.
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "sync-pin-d6")
        defer { fixture.signOut() }
        let support = try ProjectionFixtureSupport(familyId: fixture.familyId)
        try await support.seedPendingTodo(
            "t2", updatedBy: fixture.parentMemberId, updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let repo = TodoRepository()
        repo.operationActorUIDProvider = { fixture.uid }
        repo.syncStorageProbe.onAcknowledgement = { _ in
            throw TodoLifecycleAPIError.network("acknowledgement interrupted")
        }
        let retry = PinGate()
        repo.operationDrainRetryWait = { _ in try await retry.suspend() }

        try await repo.toggleTodoStatus(
            familyId: fixture.familyId, todoId: "t2", currentStatus: .pending,
            actorMemberId: fixture.parentMemberId, occurredOn: nil
        )
        await retry.waitUntilStarted()
        #expect(try await support.read("todos", "t2")["status"] as? String == TodoStatus.done.rawValue)
        let operations = try await operationsCollection(fixture).getDocuments(source: .server).documents
        let id = try #require(operations.first?.documentID)
        #expect(operations.count == 1)
        #expect(operations.first?.data()["state"] as? String == TodoMutationState.queued.rawValue)

        // The other parent's Revert: the field set transitionFields writes for done -> pending.
        try await support.merge("todos", "t2", [
            "status": TodoStatus.pending.rawValue, "completed_at": NSNull(), "completed_by": NSNull(),
            "occurred_on": NSNull(), "updated_at": Date(timeIntervalSince1970: 1_700_000_500), "updated_by": "other-parent"
        ])
        #expect(try await support.read("todos", "t2")["status"] as? String == TodoStatus.pending.rawValue)

        // The ack works again: the retry drain uses the real ack transaction.
        repo.syncStorageProbe.onAcknowledgement = nil
        let recovery = try #require(repo.operationDrainRetries[fixture.familyId])
        retry.finish()
        await recovery.value

        #expect(try await support.read("todos", "t2")["status"] as? String == TodoStatus.done.rawValue,
                "the replayed Complete overwrote the other parent's Revert")
        #expect(try await operationState(fixture, id) == TodoMutationState.acknowledged.rawValue)
    }
}

// MARK: - Support

@MainActor
private func pinRepository(_ api: PinServerMutationAPI, _ fixture: AuthenticatedFamilyFixture) -> TodoRepository {
    let repo = TodoRepository(serverMutationAPI: api)
    repo.operationActorUIDProvider = { fixture.uid }
    // A retry timer that fires would start a drain the test did not ask for; these pins drive every drain.
    repo.operationDrainRetryWait = { _ in throw CancellationError() }
    return repo
}

@MainActor
private func shiftPayload(_ fixture: AuthenticatedFamilyFixture, _ todoId: String) -> TodoScheduleShiftPayload {
    TodoScheduleShiftPayload(
        targetTodoId: todoId, offset: DateComponents(day: 1), affectedTodoIds: [todoId],
        actorMemberId: fixture.parentMemberId,
        expectedUpdatedAtByTodoId: [todoId: Date(timeIntervalSince1970: 1_700_000_000)]
    )
}

/// Rules accept a queued scheduleShift only when its target Todo exists. The fake API never reads it.
@MainActor
private func seedShiftTarget(_ fixture: AuthenticatedFamilyFixture, _ todoId: String) async throws {
    try await ProjectionFixtureSupport(familyId: fixture.familyId).seedPendingTodo(
        todoId, updatedBy: fixture.parentMemberId, updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
}

@MainActor
private func operationsCollection(_ fixture: AuthenticatedFamilyFixture) -> CollectionReference {
    UserRepository.firestoreDB.collection("family").document(fixture.familyId).collection("operations")
}

@MainActor
private func operationState(_ fixture: AuthenticatedFamilyFixture, _ id: String) async throws -> String? {
    try await operationsCollection(fixture).document(id).getDocument(source: .server).data()?["state"] as? String
}

@MainActor
private func waitForPendingWrites() async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        UserRepository.firestoreDB.waitForPendingWrites { error in
            if let error { continuation.resume(throwing: error) } else { continuation.resume() }
        }
    }
}

/// Answers every apply with the committed rows of the shift's scope, or with `error`. With `holdFirstCall` set,
/// the first apply waits at that gate until the test finishes it.
@MainActor
private final class PinServerMutationAPI: TodoServerMutationAPI, @unchecked Sendable {
    var error: TodoLifecycleAPIError?
    var holdFirstCall: PinGate?
    private(set) var appliedOperationIDs: [String] = []

    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        appliedOperationIDs.append(operation.id)
        if appliedOperationIDs.count == 1, let holdFirstCall { try await holdFirstCall.suspend() }
        if let error { throw error }
        guard case .scheduleShift(let payload) = operation.payload else {
            throw TodoLifecycleAPIError.invalidRequest("the pins send schedule shifts only")
        }
        let committedAt = Date(timeIntervalSince1970: 1_700_000_100)
        let todos = payload.affectedTodoIds.map { todoId in
            Todo(
                id: todoId, title: todoId, sortOrder: 1, windowStart: "2026-11-02", windowEnd: "2026-11-02",
                precision: .day, dueAt: nil, memo: nil, status: .pending, updatedAt: committedAt,
                completedAt: nil, taskType: nil, createdAt: nil
            )
        }
        return TodoMutationResult(updatedAt: committedAt, activityId: nil, acknowledgedAt: committedAt, todos: todos)
    }
}

@MainActor
private final class PinGate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var started: CheckedContinuation<Void, Never>?

    var isHeld: Bool { continuation != nil }

    func suspend() async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            started?.resume()
            started = nil
        }
    }

    func waitUntilStarted() async {
        if continuation != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func finish() {
        continuation?.resume()
        continuation = nil
    }
}

private struct SyncDefectPinEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping the sync defect pins"
}
