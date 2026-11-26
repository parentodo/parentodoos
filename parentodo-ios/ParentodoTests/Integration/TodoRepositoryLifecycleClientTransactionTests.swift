import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository client lifecycle transactions", .serialized, .tags(.integration), .todoCreatorScan)
struct TodoRepositoryLifecycleClientTransactionTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else { throw ClientLifecycleSkip() }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("archive drains through Firestore without the lifecycle API")
    @MainActor func archiveUsesClientTransaction() async throws {
        let fixture = try await family()
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        try await todo(familyId, id: "todo-1", status: .pending)
        let api = RecordingClientLifecycleAPI()
        let repo = makeRepository(api, uid: fixture.uid)

        try await repo.archiveTodo(familyId: familyId, todoId: "todo-1", actorMemberId: fixture.parentMemberId)

        let data = try await todoData(familyId, "todo-1")
        #expect(data["status"] as? String == "archived")
        #expect(data["previous_status"] as? String == "pending")
        #expect(data["archived_by"] as? String == fixture.parentMemberId)
        #expect(data["archived_at"] is Timestamp)
        #expect(data["pending_purge_at"] is Timestamp)
        #expect(data["completion_provenance"] is NSNull)
        #expect(api.applyCount == 0)
    }

    @Test("transition drains through Firestore without the lifecycle API")
    @MainActor func transitionUsesClientTransaction() async throws {
        let fixture = try await family()
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        try await todo(familyId, id: "todo-1", status: .pending)
        let api = RecordingClientLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        var queued: TodoMutationOperation?
        repo.operationActorUIDProvider = { fixture.uid }
        repo.syncStorageProbe.onWriteOperation = { queued = $0 }
        repo.syncStorageProbe.onAcknowledgement = { _ in }

        try await repo.toggleTodoStatus(
            familyId: familyId,
            todoId: "todo-1",
            currentStatus: .pending,
            actorMemberId: fixture.parentMemberId,
            occurredOn: "2026-11-07"
        )
        _ = try await repo.replay(try #require(queued))

        let data = try await todoData(familyId, "todo-1")
        #expect(data["status"] as? String == "done")
        #expect(data["completed_by"] as? String == fixture.parentMemberId)
        #expect(data["occurred_on"] as? String == "2026-11-07")
        #expect(data["completed_at"] is Timestamp)
        #expect(api.applyCount == 0)
    }

    @Test("restore drains through Firestore without the lifecycle API")
    @MainActor func restoreUsesClientTransaction() async throws {
        let fixture = try await family()
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        try await todo(familyId, id: "todo-1", status: .archived)
        let api = RecordingClientLifecycleAPI()
        let repo = makeRepository(api, uid: fixture.uid)

        try await repo.restoreTodo(familyId: familyId, todoId: "todo-1", actorMemberId: fixture.parentMemberId)

        let data = try await todoData(familyId, "todo-1")
        #expect(data["status"] as? String == "pending")
        #expect(data["previous_status"] is NSNull)
        #expect(data["pending_purge_at"] is NSNull)
        #expect(data["completion_provenance"] is NSNull)
        #expect(api.applyCount == 0)
    }

    @Test("Q-07: restore recomputes a pending Guide Todo from the current birth date and keeps a pinned one")
    @MainActor func restoreRecomputesGuideWindowThroughRules() async throws {
        let fixture = try await family()
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let support = try ProjectionFixtureSupport(familyId: familyId)
        try await support.patch("members", "child-restore", [
            "name": "Child", "role": "child", "user_id": NSNull(),
            "birth_date": Timestamp(date: try #require(CivilDatePolicy.parse("2026-01-20"))),
            "birth_civil_date": "2026-01-20", "archived_at": NSNull(), "deleted_at": NSNull(),
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "updated_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000))
        ])
        let guideFields: [String: Any] = [
            "subject_kind": SubjectKind.member.rawValue, "subject_member_id": "child-restore",
            "guide_id": "guide-restore", "guide_version": 1,
            "anchor_ref": ["owner_member_id": "child-restore", "kind": AnchorKind.birthDate.rawValue],
            "schedule_rule": ["calendar": "gregorian", "distance": ["month": 2], "windowDuration": ["day": 14]],
            "precision": Precision.period.rawValue,
            // The window the earlier birth date 2026-01-10 produced.
            "window_start": "2026-03-10", "window_end": "2026-03-23"
        ]
        try await todo(familyId, id: "guide-plain", status: .archived, overrides: guideFields)
        try await todo(familyId, id: "guide-pinned", status: .archived, overrides: guideFields.merging([
            "shift_intent": ["kind": "pinned", "start": "2026-03-10", "end": "2026-03-23", "precision": "period"]
        ]) { _, pinned in pinned })
        // A school-entry Todo reads its anchor from the subscription document inside the transaction.
        try await support.patch("guideSubscriptions", "sub-restore", [
            "guide_id": "guide-restore", "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": "child-restore",
            "anchor_ref": ["owner_member_id": "child-restore", "kind": AnchorKind.schoolEntryDate.rawValue],
            "anchor": ["kind": AnchorKind.schoolEntryDate.rawValue, "date": "2027-03-01"],
            "guide_version": 1, "updated_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000))
        ])
        try await todo(familyId, id: "guide-school", status: .archived, overrides: guideFields.merging([
            "subscription_id": "sub-restore",
            "anchor_ref": ["owner_member_id": "child-restore", "kind": AnchorKind.schoolEntryDate.rawValue],
            "schedule_rule": ["calendar": "gregorian", "distance": ["year": 1], "windowDuration": "early"],
            "precision": Precision.monthPortion.rawValue,
            "window_start": "2027-03-01", "window_end": "2027-03-10"
        ]) { _, school in school })
        let repo = makeRepository(RecordingClientLifecycleAPI(), uid: fixture.uid)

        try await repo.restoreTodo(familyId: familyId, todoId: "guide-plain", actorMemberId: fixture.parentMemberId)
        try await repo.restoreTodo(familyId: familyId, todoId: "guide-pinned", actorMemberId: fixture.parentMemberId)
        try await repo.restoreTodo(familyId: familyId, todoId: "guide-school", actorMemberId: fixture.parentMemberId)

        let plain = try await todoData(familyId, "guide-plain")
        #expect(plain["status"] as? String == "pending")
        #expect(plain["window_start"] as? String == "2026-03-20")
        #expect(plain["window_end"] as? String == "2026-04-02")
        let pinned = try await todoData(familyId, "guide-pinned")
        #expect(pinned["status"] as? String == "pending")
        #expect(pinned["window_start"] as? String == "2026-03-10")
        #expect(pinned["window_end"] as? String == "2026-03-23")
        let school = try await todoData(familyId, "guide-school")
        #expect(school["window_start"] as? String == "2028-03-01")
        #expect(school["window_end"] as? String == "2028-03-10")
    }

    @Test("an invalid queued state transition is rejected and leaves the Todo unchanged")
    @MainActor func drainFailureMarksOperationRejected() async throws {
        let fixture = try await family()
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        try await todo(familyId, id: "todo-1", status: .archived)
        let api = RecordingClientLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        repo.operationActorUIDProvider = { fixture.uid }
        repo.syncStorageProbe.onAcknowledgement = { _ in }
        let expected = Date(timeIntervalSince1970: 1_700_000_000)
        let operation = TodoMutationOperation(
            familyId: familyId,
            todoId: "todo-1",
            payload: .archiveTodo(TodoLifecyclePayload(
                todoId: "todo-1",
                actorMemberId: fixture.parentMemberId,
                expectedUpdatedAt: expected
            )),
            expectedUpdatedAt: expected,
            actorUID: fixture.uid
        )
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        try await familyRef.collection("operations").document(operation.id)
            .setData(TodoRepository.operationDocumentData(operation))

        await repo.drainOperations(familyId: familyId)

        let persisted = try await familyRef.collection("operations").document(operation.id)
            .getDocument(source: .server).data()
        #expect(persisted?["state"] as? String == "rejected")
        #expect(persisted?["last_error_code"] as? String == "stale")
        let data = try await todoData(familyId, "todo-1")
        #expect(data["status"] as? String == "archived")
        #expect(api.applyCount == 0)
    }

    @MainActor
    private func makeRepository(_ api: RecordingClientLifecycleAPI, uid: String) -> TodoRepository {
        let repo = TodoRepository(lifecycleAPI: api)
        repo.operationActorUIDProvider = { uid }
        repo.syncStorageProbe.onWriteOperation = { _ in }
        repo.syncStorageProbe.onAcknowledgement = { _ in }
        return repo
    }

    /// A signed-in parent and the family the app created for it; Rules let only members write it.
    @MainActor
    private func family() async throws -> AuthenticatedFamilyFixture {
        try await AuthenticatedFamilyFixture.make(prefix: "integ-client-lifecycle")
    }

    @MainActor
    private func todo(
        _ familyId: String, id: String, status: TodoStatus, overrides: [String: Any] = [:]
    ) async throws {
        let archived = status == .archived
        var fields: [String: Any] = [
            "title": id, "subject_kind": SubjectKind.family.rawValue,
            "subject_member_id": NSNull(), "guide_id": NSNull(), "source_guide_id": NSNull(),
            "source_guide_item_id": NSNull(), "subscription_id": NSNull(), "guide_version": NSNull(),
            "anchor_ref": NSNull(), "anchor_offset": NSNull(), "schedule_rule": NSNull(),
            "shift_intent": ["kind": "none"], "sort_order": 1,
            "window_start": "2026-06-01", "window_end": "2026-06-08",
            "precision": Precision.day.rawValue, "status": status.rawValue,
            "memo": NSNull(), "completed_at": NSNull(), "completed_by": NSNull(),
            "archived_at": archived ? Timestamp(date: Date()) : NSNull(),
            "archived_by": archived ? "parent-1" : NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": archived
                ? Timestamp(date: Date().addingTimeInterval(30 * 24 * 60 * 60))
                : NSNull(),
            "previous_status": archived ? "pending" : NSNull(),
            "completion_provenance": NSNull(), "task_type": NSNull(),
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_699_999_000)),
            "updated_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "updated_by": "fixture"
        ]
        fields.merge(overrides) { _, override in override }
        try await ProjectionFixtureSupport(familyId: familyId).patch("todos", id, fields)
        _ = try await TodoRepository().fetchTodos(familyId: familyId)
    }

    @MainActor
    private func todoData(_ familyId: String, _ todoId: String) async throws -> [String: Any] {
        let snapshot = try await UserRepository.firestoreDB.collection("family")
            .document(familyId).collection("todos").document(todoId)
            .getDocument(source: .server)
        return try #require(snapshot.data())
    }
}

@MainActor
private final class RecordingClientLifecycleAPI: TodoLifecycleAPIClient, @unchecked Sendable {
    var applyCount = 0

    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        applyCount += 1
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func hardDeleteExpiredTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func upgradeGuide(
        guideId: String,
        subjectMemberId: String,
        toVersion: Int,
        expectedSubscriptionUpdatedAt: Date?
    ) async throws {}

    func unsubscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date?
    ) async throws {}

    func shiftChain(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws {}

    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt] {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws -> [Todo] {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }
}

private struct ClientLifecycleSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
