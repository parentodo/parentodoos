import Foundation
import Testing
@testable import Parentodo

// Defect pins of the M-SYNC design (design-msync-v2.md, section 10) that run without the emulator. Each test asserts
// what the code does TODAY and names the defect and the decided rule that will change it. The fix commit for that
// rule replaces the pin with the decided assertion; until then a failing pin means the behavior changed without that
// fix. The emulator pins (D2, D3, D4, D6) are in Integration/SyncDefectPinIntegrationTests.swift.
@Suite("Sync defect pins", .serialized) @MainActor
struct SyncDefectPinTests {
    @Test("D5 a listener refresh shows a queued Complete as pending")
    func d5ListenerRefreshShowsAQueuedCompleteAsPending() async throws {
        // Pin for D5 (lead call LC-S6). A toggle finishes its lineage when the enqueue returns, and mergedTodos
        // projects only queued creates, so the next listener refresh rebuilds the row from the authoritative pending
        // row while the Complete is still queued. Fails when mergedTodos projects the queued status op (done).
        let (store, repo) = try await makeLoadedStore()
        let pending = makeTodo(id: "t2")
        repo.emitTodos([pending])
        repo.emitOperations([])
        #expect(status(store, "t2") == .pending)

        let toggle = try #require(store.toggleTodo("t2"))
        #expect(status(store, "t2") == .done, "the tap shows done at once")
        await toggle.value
        #expect(repo.toggleCalled)

        repo.emitOperations([queuedComplete(of: pending)])
        repo.emitTodos([pending])

        #expect(store.mutationOperations.map(\.state) == [.queued])
        #expect(status(store, "t2") == .pending, "the queued Complete flipped back to pending on screen")
    }

    @Test("D7 Swift half: an internal callable error stays queued for retry")
    func d7InternalCallableErrorStaysQueuedForRetry() {
        // Swift half of the D7 pin (SY-11, lead call LC-S5); the Node half is functions/test/sync-defect-pins.test.js.
        // not_active_parent, not_family_member and actor_member_mismatch reach the device as the callable's generic
        // internal error. The device classifies it as .server, which is retryable, so the drain keeps the op queued
        // and retries it forever. LC-S5 is a server fix (those reasons become permission-denied); its commit changes
        // the body below to the new reply, and this pin then asserts .permissionDenied and a rejection.
        let body = Data(#"{"error":{"status":"INTERNAL","message":"The operation could not be completed."}}"#.utf8)

        let error = TodoLifecycleErrorClassifier.classify(data: body, status: 500)

        #expect(error == .server("The operation could not be completed."))
        #expect(TodoMutationErrorCode.server.isRetryable)
        #expect(TodoMutationTerminalMapper.map(.server) == .remainQueued(.server))
    }

    @Test("D8 the first operations snapshot raises no alert for an own rejected op")
    func d8FirstOperationsSnapshotRaisesNoAlertForAnOwnRejectedOp() async throws {
        // Pin for D8 (SY-09, owner decision Q-H). The first ops snapshot of a session is a silent baseline, so a
        // rejection that landed while the app was closed is never shown. Fails when the launch alerts it once.
        let (store, repo) = try await makeLoadedStore()
        let rejected = rejectedShift()

        repo.emitOperations([rejected])

        #expect(store.mutationOperations.map(\.id) == [rejected.id])
        #expect(store.mutationError == nil)
        #expect(store.lastError == nil)
    }

    // MARK: - Support

    private static let familyId = "family-1"
    private static let uid = "user-1"
    private static let revision = Date(timeIntervalSince1970: 1_704_067_200)

    private func makeLoadedStore() async throws -> (FamilyDataStore, MockTodoRepository) {
        let repo = MockTodoRepository()
        repo.stubbedMembers = [FamilyMemberInfo(
            id: "parent-1", name: "Parent", role: "parent", gender: "female",
            isBorn: true, birthDate: nil, userId: Self.uid
        )]
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        try await store.prepareFamilyContext(familyId: Self.familyId, uid: Self.uid)
        return (store, repo)
    }

    private func status(_ store: FamilyDataStore, _ id: String) -> TodoStatus? {
        store.todos.first { $0.id == id }?.status
    }

    private func makeTodo(id: String) -> Todo {
        Todo(
            id: id, guideId: "guide-1", subscriptionId: "guide-1__child-1",
            title: "Todo \(id)", scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            sortOrder: 1, windowStart: "2026-06-01", windowEnd: "2026-06-02", precision: .day,
            dueAt: nil, memo: nil, status: .pending, updatedAt: Self.revision,
            completedBy: nil, completedAt: nil, occurredOn: nil, taskType: nil, createdAt: nil,
            pendingPurgeAt: nil, previousStatus: nil
        )
    }

    /// The op toggleTodoStatus enqueues for a Complete of `todo`, as this device's queued op.
    private func queuedComplete(of todo: Todo) -> TodoMutationOperation {
        TodoMutationOperation(
            id: "operation-d5-complete",
            familyId: Self.familyId,
            todoId: todo.id,
            payload: .statusTransition(TodoStatusTransitionPayload(
                todoId: todo.id, from: .pending, to: .done, actorMemberId: "parent-1", expectedUpdatedAt: Self.revision
            )),
            expectedUpdatedAt: Self.revision,
            actorUID: Self.uid,
            createdAt: Self.revision
        )
    }

    private func rejectedShift() -> TodoMutationOperation {
        TodoMutationOperation(
            id: "operation-d8-rejected",
            familyId: Self.familyId,
            actorUID: Self.uid,
            payload: .scheduleShift(TodoScheduleShiftPayload(
                targetTodoId: "t1", offset: DateComponents(day: 1), affectedTodoIds: ["t1"],
                actorMemberId: "parent-1", expectedUpdatedAtByTodoId: ["t1": Self.revision]
            ))
        ).withServerState(
            state: .rejected, attemptCount: 1, lastErrorCode: .stale, updatedAt: Self.revision.addingTimeInterval(60)
        )
    }
}
