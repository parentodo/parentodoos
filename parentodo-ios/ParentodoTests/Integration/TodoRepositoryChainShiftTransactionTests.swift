import Foundation
import Testing
import FirebaseFirestore
@testable import Parentodo

@Suite("TodoRepository Chain Shift Transactions", .serialized, .tags(.integration))
struct TodoRepositoryChainShiftTransactionTests {
    init() async {
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }
    @Test("chain shift routes canonical scope and revisions to the lifecycle boundary")
    @MainActor
    func chainShiftRoutesCanonicalPayload() async throws {
        let api = RecordingChainLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        repo.operationActorUIDProvider = { "test-uid" }
        repo.operationEnqueueOverride = { _ in }
        repo.operationAcknowledgementOverride = { _ in }
        let revision = Date(timeIntervalSince1970: 1_700_000_000)
        let offset = DateComponents(day: 2)

        let committed = try await repo.shiftTodosWithChainCommitted(
            familyId: "family-1",
            payload: TodoScheduleShiftPayload(
                targetTodoId: "todo-2",
                offset: offset,
                affectedTodoIds: ["todo-3", "todo-1", "todo-2", "todo-1"],
                actorMemberId: "parent-1",
                expectedUpdatedAtByTodoId: ["todo-1": revision, "todo-2": revision, "todo-3": revision]
            )
        )

        #expect(committed.map(\.id) == ["todo-1", "todo-2", "todo-3"])

        let request = try #require(api.requests.first)
        #expect(request.familyId == "family-1")
        #expect(request.targetTodoId == "todo-2")
        #expect(request.affectedTodoIds == ["todo-1", "todo-2", "todo-3"])
        #expect(request.offset == offset)
        #expect(request.revisions == ["todo-1": revision, "todo-2": revision, "todo-3": revision])
    }

    @Test("committed chain shift survives acknowledgement failure and replays the same operation")
    @MainActor
    func chainShiftPreservesCommitAfterAcknowledgementFailure() async throws {
        let api = RecordingChainLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        repo.operationActorUIDProvider = { "test-uid" }
        var queued: TodoMutationOperation?
        repo.operationEnqueueOverride = { queued = $0 }
        repo.operationAcknowledgementOverride = { _ in
            throw TodoLifecycleAPIError.network("acknowledgement interrupted")
        }
        let revision = Date(timeIntervalSince1970: 1_700_000_000)

        let committed = try await repo.shiftTodosWithChainCommitted(
            familyId: "family-ack",
            payload: TodoScheduleShiftPayload(
                targetTodoId: "todo-1", offset: DateComponents(day: 1),
                affectedTodoIds: ["todo-1"], actorMemberId: "parent-1",
                expectedUpdatedAtByTodoId: ["todo-1": revision]
            )
        )
        #expect(committed.map(\.id) == ["todo-1"])
        let operation = try #require(queued)
        #expect(operation.state == .queued)
        repo.operationAcknowledgementOverride = { _ in }
        let replayed = try await repo.replay(operation)

        #expect(replayed.todos == committed)
        #expect(api.operationIDs == [operation.id, operation.id])
    }

    @Test("a drain requested during a suspended failing ACK survives until bounded retry")
    @MainActor
    func deferredAcknowledgementRetainsDrainRequest() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "ack-retry")
        defer { fixture.signOut() }
        let api = RecordingChainLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        let ack = DeferredAcknowledgement()
        let retry = DeferredAcknowledgement()
        repo.operationAcknowledgementOverride = { _ in try await ack.suspend() }
        repo.operationDrainRetryWait = { _ in try await retry.suspend() }
        func operation(_ id: String) -> TodoMutationOperation {
            TodoMutationOperation(
                id: id, familyId: fixture.familyId, actorUID: fixture.uid,
                payload: .scheduleShift(TodoScheduleShiftPayload(
                    targetTodoId: id, offset: DateComponents(day: 1), affectedTodoIds: [id],
                    actorMemberId: fixture.parentMemberId,
                    expectedUpdatedAtByTodoId: [id: Date(timeIntervalSince1970: 1)]
                ))
            )
        }
        try await seedShiftTargets(fixture, ["first", "second"])
        let collection = UserRepository.firestoreDB.collection("family").document(fixture.familyId)
            .collection("operations")
        let first = operation("first")
        try await collection.document(first.id).setData(TodoRepository.operationDocumentData(first))
        let initial = Task { await repo.drainOperations(familyId: fixture.familyId) }
        await ack.waitUntilStarted()
        let second = operation("second")
        try await collection.document(second.id).setData(TodoRepository.operationDocumentData(second))
        await repo.drainOperations(familyId: fixture.familyId)
        ack.finish(throwing: TodoLifecycleAPIError.network("ACK interrupted"))
        await initial.value
        await retry.waitUntilStarted()
        #expect(api.operationIDs == [first.id])
        #expect(repo.operationDrainFamilies.contains(repo.pendingOperationDrainKey(familyId: fixture.familyId)))
        let recovery = try #require(repo.operationDrainRetries[fixture.familyId])
        repo.operationAcknowledgementOverride = nil
        retry.finish()
        await recovery.value
        #expect(api.operationIDs == [first.id, first.id, second.id])
        let persisted = try await collection.getDocuments(source: .server)
        #expect(persisted.documents.count == 2)
        #expect(persisted.documents.allSatisfy { $0.data()["state"] as? String == "acknowledged" })
        #expect(!repo.operationDrainFamilies.contains(repo.pendingOperationDrainKey(familyId: fixture.familyId)))
    }

    @Test("direct replay retries deferred ACKs beyond three failures with capped backoff")
    @MainActor
    func directReplayEventuallyRecovers() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "replay-recovery")
        defer { fixture.signOut() }
        let api = RecordingChainLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        let retry = DeferredAcknowledgement()
        var delays: [Duration] = []
        repo.operationDrainRetryWait = { delay in
            delays.append(delay)
            try await retry.suspend()
        }
        repo.operationAcknowledgementOverride = { _ in throw TodoLifecycleAPIError.network("offline ACK") }
        try await seedShiftTargets(fixture, ["target"])
        let operation = TodoMutationOperation(
            familyId: fixture.familyId, actorUID: fixture.uid, payload: .scheduleShift(TodoScheduleShiftPayload(
                targetTodoId: "target", offset: DateComponents(day: 1), affectedTodoIds: ["target"],
                actorMemberId: fixture.parentMemberId,
                expectedUpdatedAtByTodoId: ["target": Date(timeIntervalSince1970: 1)]
            ))
        )
        let document = UserRepository.firestoreDB.collection("family").document(fixture.familyId)
            .collection("operations").document(operation.id)
        try await document.setData(TodoRepository.operationDocumentData(operation))
        let committed = try await repo.replay(operation)
        #expect(committed.todos.map(\.id) == ["target"])
        for attempt in 1...6 {
            await retry.waitUntilStarted()
            #expect(api.operationIDs.count == attempt)
            let task = try #require(repo.operationDrainRetries[fixture.familyId])
            if attempt == 6 { repo.operationAcknowledgementOverride = nil }
            retry.finish()
            await task.value
        }
        #expect(delays == [1, 2, 4, 8, 16, 16].map { Duration.seconds($0) })
        #expect(api.operationIDs == Array(repeating: operation.id, count: 7))
        let persisted = try await document.getDocument(source: .server)
        #expect(persisted.data()?["state"] as? String == "acknowledged")
    }

    @Test("oversized Activity rejects its queued operation without ACK or retry and allows the drain to finish")
    @MainActor
    func oversizedActivityIsTerminal() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "activity-size")
        defer { fixture.signOut() }
        let api = RecordingChainLifecycleAPI()
        api.error = TodoLifecycleAPIError.activityTooLarge
        let repo = TodoRepository(lifecycleAPI: api)
        var acknowledged = false
        repo.operationAcknowledgementOverride = { _ in acknowledged = true }
        try await seedShiftTargets(fixture, ["target"])
        let operation = TodoMutationOperation(
            familyId: fixture.familyId, actorUID: fixture.uid,
            payload: .scheduleShift(TodoScheduleShiftPayload(
                targetTodoId: "target", offset: DateComponents(day: 1), affectedTodoIds: ["target"],
                actorMemberId: fixture.parentMemberId,
                expectedUpdatedAtByTodoId: ["target": Date(timeIntervalSince1970: 1)]
            ))
        )
        let document = UserRepository.firestoreDB.collection("family").document(fixture.familyId)
            .collection("operations").document(operation.id)
        try await document.setData(TodoRepository.operationDocumentData(operation))
        await repo.drainOperations(familyId: fixture.familyId)
        let persisted = try await document.getDocument(source: .server)
        #expect(persisted.data()?["state"] as? String == "rejected")
        #expect(persisted.data()?["last_error_code"] as? String == "invalid_request")
        #expect(!acknowledged)
        #expect(repo.operationDrainRetries[fixture.familyId] == nil)
        #expect(!repo.operationDrainFamilies.contains(fixture.familyId))
        await repo.drainOperations(familyId: fixture.familyId)
        #expect(api.operationIDs == [operation.id])
    }

    /// End-to-end month shift for the reported case: a committed custom Todo with the
    /// monthPortion window "early Nov" moves to December through the real repository,
    /// Firestore rules and lifecycle callable, and stays decodable afterwards.
    @Test("a committed custom Todo shifts one month through the lifecycle boundary")
    @MainActor func committedCustomTodoMonthShift() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "custom-shift")
        defer { fixture.signOut() }
        let todoId = "custom-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20).lowercased())"
        let updatedAt = Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000))
        let support = try ProjectionFixtureSupport(familyId: fixture.familyId)
        try await support.patch("todos", todoId, [
            "title": "meet my brother",
            "subject_kind": SubjectKind.family.rawValue,
            "subject_member_id": NSNull(),
            "guide_id": NSNull(),
            "source_guide_id": NSNull(),
            "source_guide_item_id": NSNull(),
            "subscription_id": NSNull(),
            "guide_version": NSNull(),
            "anchor_ref": NSNull(),
            "anchor_offset": NSNull(),
            "schedule_rule": NSNull(),
            "shift_intent": [
                "kind": "pinned",
                "start": "2026-11-01",
                "end": "2026-11-10",
                "precision": Precision.monthPortion.rawValue
            ],
            "sort_order": 1,
            "window_start": "2026-11-01",
            "window_end": "2026-11-10",
            "precision": Precision.monthPortion.rawValue,
            "status": TodoStatus.pending.rawValue,
            "memo": NSNull(),
            "completed_at": NSNull(),
            "completed_by": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull(),
            "task_type": NSNull(),
            "created_at": updatedAt,
            "updated_at": updatedAt,
            "updated_by": fixture.parentMemberId
        ])

        let api = TodoLifecycleAPIClientRepository()
        let repo = TodoRepository(lifecycleAPI: api, serverMutationAPI: api)
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: FamilyRepository(),
            userRepo: UserRepository()
        )
        store.familyId = fixture.familyId
        store.currentUserId = fixture.uid
        store.members = try await repo.fetchMembers(familyId: fixture.familyId)
        store.todos = try await repo.fetchTodos(familyId: fixture.familyId)
        #expect(store.todos.contains { $0.id == todoId })

        await store.applyCustomShift(todoId: todoId, newStartDate: "2026-12-01")

        #expect(store.lastError == nil, "lastError: \(store.lastError ?? "nil")")
        let shifted = store.todos.first { $0.id == todoId }
        #expect(shifted?.windowStart == "2026-12-01")
        #expect(shifted?.windowEnd == "2026-12-10")
        let stored = try await support.read("todos", todoId)
        #expect(stored["window_start"] as? String == "2026-12-01")
        #expect(stored["window_end"] as? String == "2026-12-10")
        #expect(stored["anchor_offset"] is NSNull)
    }

    /// End-to-end solo relative shift: the callable is the authoritative writer, so the
    /// committed snapshot must carry the accumulated relative offset and stay decodable.
    @Test("a committed solo relative shift accumulates and round-trips through the lifecycle boundary")
    @MainActor func committedSoloRelativeShiftAccumulatesAndRoundTrips() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "solo-shift")
        defer { fixture.signOut() }
        let todoId = "solo-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20).lowercased())"
        let updatedAt = Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000))
        let subscriptionId = "guide-solo__\(fixture.parentMemberId)"
        let support = try ProjectionFixtureSupport(familyId: fixture.familyId)
        try await support.patch("todos", todoId, [
            "title": "solo shift",
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": fixture.parentMemberId,
            "guide_id": "guide-solo",
            "source_guide_id": "guide-solo",
            "source_guide_item_id": "item-1",
            "subscription_id": subscriptionId,
            "guide_version": 1,
            "anchor_ref": ["kind": AnchorKind.birthDate.rawValue, "owner_member_id": fixture.parentMemberId],
            "anchor_offset": ["day": 3],
            "schedule_rule": NSNull(),
            "shift_intent": ["kind": "relativeOffset", "offset": ["day": 3]],
            "sort_order": 1,
            "window_start": "2026-04-13",
            "window_end": "2026-04-13",
            "precision": Precision.day.rawValue,
            "status": TodoStatus.pending.rawValue,
            "memo": NSNull(),
            "completed_at": NSNull(),
            "completed_by": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull(),
            "task_type": NSNull(),
            "created_at": updatedAt,
            "updated_at": updatedAt,
            "updated_by": fixture.parentMemberId,
        ])

        let api = TodoLifecycleAPIClientRepository()
        let repo = TodoRepository(lifecycleAPI: api, serverMutationAPI: api)
        let committed = try await repo.shiftTodosWithChainCommitted(
            familyId: fixture.familyId,
            payload: TodoScheduleShiftPayload(
                targetTodoId: todoId,
                offset: DateComponents(day: 2),
                affectedTodoIds: [todoId],
                actorMemberId: fixture.parentMemberId,
                expectedUpdatedAtByTodoId: [todoId: updatedAt.dateValue()],
                mode: .soloRelative
            )
        )

        let shifted = try #require(committed.first)
        #expect(shifted.windowStart == "2026-04-15")
        guard case .relativeOffset(let offset)? = shifted.shiftIntent else {
            Issue.record("committed Todo must carry a relative offset intent")
            return
        }
        #expect(offset.day == 5)

        let stored = try await support.read("todos", todoId)
        let storedIntent = try #require(stored["shift_intent"] as? [String: Any])
        let storedOffset = try #require(storedIntent["offset"] as? [String: Any])
        #expect(Set(storedOffset.keys) == Set(["year", "month", "week_of_year", "day"]))
        #expect(storedOffset["day"] as? Int == 5)
        #expect(stored["window_start"] as? String == "2026-04-15")

        let fetched = try await repo.fetchTodos(familyId: fixture.familyId)
        #expect(fetched.contains { $0.id == todoId }, "the committed Todo must survive client decoding")
    }

    @Test("chain shift propagates server errors without pre-boundary Firestore mutation")
    @MainActor
    func chainShiftPropagatesServerError() async throws {
        let api = RecordingChainLifecycleAPI()
        api.error = TodoLifecycleAPIError.stale
        let repo = TodoRepository(lifecycleAPI: api)
        repo.operationActorUIDProvider = { "test-uid" }
        repo.operationEnqueueOverride = { _ in }
        repo.operationAcknowledgementOverride = { _ in }

        await #expect(throws: TodoLifecycleAPIError.stale) {
            _ = try await repo.shiftTodosWithChainCommitted(
                familyId: "family-2",
                payload: TodoScheduleShiftPayload(
                    targetTodoId: "todo-1",
                    offset: DateComponents(day: 1),
                    affectedTodoIds: ["todo-1", "todo-2"],
                    actorMemberId: "parent-1",
                    expectedUpdatedAtByTodoId: [
                        "todo-1": Date(timeIntervalSince1970: 1_700_000_000),
                        "todo-2": Date(timeIntervalSince1970: 1_700_000_000)
                    ]
                )
            )
        }
        #expect(api.requests.count == 1)
    }
}

/// Rules accept a queued scheduleShift only when its target Todo exists, so the drain tests
/// seed each target as a pending family Todo. The recording API never reads them.
@MainActor
private func seedShiftTargets(_ fixture: AuthenticatedFamilyFixture, _ todoIds: [String]) async throws {
    let support = try ProjectionFixtureSupport(familyId: fixture.familyId)
    let updatedAt = Timestamp(date: Date(timeIntervalSince1970: 1))
    for todoId in todoIds {
        try await support.patch("todos", todoId, [
            "title": todoId, "subject_kind": SubjectKind.family.rawValue,
            "subject_member_id": NSNull(), "guide_id": NSNull(), "source_guide_id": NSNull(),
            "source_guide_item_id": NSNull(), "subscription_id": NSNull(), "guide_version": NSNull(),
            "anchor_ref": NSNull(), "anchor_offset": NSNull(), "schedule_rule": NSNull(),
            "shift_intent": ["kind": "none"], "sort_order": 1,
            "window_start": "2026-11-01", "window_end": "2026-11-01",
            "precision": Precision.day.rawValue, "status": TodoStatus.pending.rawValue,
            "memo": NSNull(), "completed_at": NSNull(), "completed_by": NSNull(),
            "archived_at": NSNull(), "archived_by": NSNull(), "deleted_at": NSNull(),
            "pending_purge_at": NSNull(), "previous_status": NSNull(), "task_type": NSNull(),
            "created_at": updatedAt, "updated_at": updatedAt, "updated_by": fixture.parentMemberId
        ])
    }
}

@MainActor
private final class DeferredAcknowledgement {
    private var continuation: CheckedContinuation<Void, Error>?
    private var started: CheckedContinuation<Void, Never>?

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

    func finish(throwing error: Error? = nil) {
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
        continuation = nil
    }
}

@MainActor
private final class RecordingChainLifecycleAPI: TodoLifecycleAPIClient, @unchecked Sendable {
    struct Request: Equatable {
        let familyId: String
        let targetTodoId: String
        let affectedTodoIds: [String]
        let offset: DateComponents
        let revisions: [String: Date]
    }
    var requests: [Request] = []
    var operationIDs: [String] = []
    var error: Error?

    func shiftChain(familyId: String, targetTodoId: String, affectedTodoIds: [String], offset: DateComponents, expectedUpdatedAtByTodoId: [String: Date]) async throws {
        requests.append(.init(familyId: familyId, targetTodoId: targetTodoId, affectedTodoIds: affectedTodoIds, offset: offset, revisions: expectedUpdatedAtByTodoId))
        if let error { throw error }
    }
    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt] {
        requests.append(.init(familyId: familyId, targetTodoId: targetTodoId, affectedTodoIds: affectedTodoIds, offset: offset, revisions: expectedUpdatedAtByTodoId))
        if let error { throw error }

        let acknowledgedAt = Date(timeIntervalSince1970: 1_700_000_001)
        let todos = try affectedTodoIds.map { todoId -> Todo in
            guard let updatedAt = expectedUpdatedAtByTodoId[todoId] else {
                throw TodoLifecycleAPIError.schema("Missing mock revision")
            }
            return Todo(
                id: todoId,
                title: "Committed \(todoId)",
                sortOrder: 0,
                windowStart: "2026-01-01",
                windowEnd: "2026-01-01",
                precision: .day,
                dueAt: nil,
                memo: nil,
                status: .pending,
                updatedAt: updatedAt,
                completedAt: nil,
                taskType: nil,
                createdAt: nil
            )
        }
        return [
            TodoLifecycleMutationReceipt(
                updatedAt: acknowledgedAt,
                acknowledgedAt: acknowledgedAt,
                todos: todos
            )
        ]
    }
    func upgradeGuide(guideId: String, subjectMemberId: String, toVersion: Int, expectedSubscriptionUpdatedAt: Date?) async throws {}
    func unsubscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws {}
    func createCustomTodos(familyId: String, request: TodoCustomTodoRequest) async throws -> [Todo] {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }
    func transitionTodoStatus(familyId: String, todoId: String, targetStatus: TodoStatus, expectedUpdatedAt: Date, occurredOn: String?) async throws -> TodoMutationResult { throw TodoLifecycleAPIError.invalidRequest("unused") }
    func archiveTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw TodoLifecycleAPIError.invalidRequest("unused") }
    func restoreTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw TodoLifecycleAPIError.invalidRequest("unused") }
    func hardDeleteExpiredTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw TodoLifecycleAPIError.invalidRequest("unused") }
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        operationIDs.append(operation.id)
        guard case .scheduleShift(let payload) = operation.payload else {
            throw TodoLifecycleAPIError.invalidRequest("unused")
        }
        let receipts = try await shiftChainCommitted(
            familyId: operation.familyId,
            targetTodoId: payload.targetTodoId,
            affectedTodoIds: payload.affectedTodoIds,
            offset: payload.offset,
            expectedUpdatedAtByTodoId: payload.expectedUpdatedAtByTodoId
        )
        let receipt = try #require(receipts.first)
        return TodoMutationResult(
            updatedAt: receipt.updatedAt,
            activityId: nil,
            acknowledgedAt: receipt.acknowledgedAt,
            todos: receipt.todos
        )
    }
}
