import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Custom todo drain queue progression", .serialized, .tags(.integration))
struct CustomTodoDrainQueueProgressionTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw CustomTodoDrainSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("an unresolvable week custom todo is rejected and the next queued operation still drains")
    @MainActor func unresolvableWeekCreateDoesNotBlockTheQueue() async throws {
        let familyId = "integ-custom-drain-\(UUID().uuidString.prefix(8))"
        let fixture = try ProjectionFixtureSupport(familyId: familyId)
        try await fixture.patchFamily([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
            "created_at": Timestamp(date: Date()),
            "updated_at": Timestamp(date: Date())
        ])
        try await fixture.patch("todos", "todo-1", pendingTodoFields())

        let repo = TodoRepository()
        repo.operationActorUIDProvider = { "test-uid" }

        let weekPayload = TodoCustomTodoCreatePayload(
            title: "Stale week",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-07-06",
            windowEnd: "2026-07-12",
            precision: .week,
            dueAt: nil,
            actorMemberId: "parent-1",
            selection: TodoDateSelection(kind: .thisWeek),
            today: "2026-07-06",
            firstWeekday: 1
        )
        let weekOperation = TodoMutationOperation(
            id: "operation-a-stale-week",
            familyId: familyId,
            actorUID: "test-uid",
            payload: .customTodoCreate(weekPayload),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let archiveOperation = TodoMutationOperation(
            id: "operation-b-archive",
            familyId: familyId,
            todoId: "todo-1",
            payload: .archiveTodo(TodoLifecyclePayload(
                todoId: "todo-1",
                actorMemberId: "parent-1",
                expectedUpdatedAt: Date(timeIntervalSince1970: 1_700_000_100)
            )),
            expectedUpdatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            actorUID: "test-uid",
            createdAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        try await familyRef.collection("operations").document(weekOperation.id)
            .setData(TodoRepository.operationDocumentData(weekOperation))
        try await familyRef.collection("operations").document(archiveOperation.id)
            .setData(TodoRepository.operationDocumentData(archiveOperation))

        await repo.drainOperations(familyId: familyId)

        let weekData = try await familyRef.collection("operations").document(weekOperation.id)
            .getDocument(source: .server).data()
        #expect(weekData?["state"] as? String == "rejected")
        let archiveData = try await familyRef.collection("operations").document(archiveOperation.id)
            .getDocument(source: .server).data()
        #expect(archiveData?["state"] as? String == "acknowledged")
        let todo = try await familyRef.collection("todos").document("todo-1")
            .getDocument(source: .server).data()
        #expect(todo?["status"] as? String == TodoStatus.archived.rawValue)
    }

    @Test("a queued custom todo with a usable receipt writes its window without the resolver")
    @MainActor func usableReceiptSkipsTheResolver() async throws {
        let familyId = "integ-custom-receipt-\(UUID().uuidString.prefix(8))"
        let fixture = try ProjectionFixtureSupport(familyId: familyId)
        try await fixture.patchFamily([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
            "created_at": Timestamp(date: Date()),
            "updated_at": Timestamp(date: Date())
        ])
        try await fixture.patch("members", "parent-1", [
            "name": "Parent",
            "role": MemberRole.parent.rawValue,
            "gender": "unknown",
            "user_id": "test-uid",
            "archived_at": NSNull(),
            "deleted_at": NSNull(),
            "created_at": Timestamp(date: Date()),
            "updated_at": Timestamp(date: Date())
        ])

        let repo = TodoRepository()
        repo.operationActorUIDProvider = { "test-uid" }
        let weekPayload = TodoCustomTodoCreatePayload(
            title: "Receipt week",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-06-29",
            windowEnd: "2026-07-05",
            precision: .week,
            dueAt: nil,
            actorMemberId: "parent-1",
            selection: TodoDateSelection(kind: .thisWeek),
            today: "2026-07-06",
            firstWeekday: 1
        )
        let operation = TodoMutationOperation(
            id: "operation-receipt-week",
            familyId: familyId,
            actorUID: "test-uid",
            payload: .customTodoCreate(weekPayload),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let todoId = CustomTodoDocumentBuilder.todoId(
            operationId: operation.id,
            subjectMemberId: nil
        )
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        try await familyRef.collection("operations").document(operation.id)
            .setData(TodoRepository.operationDocumentData(operation))
        try await familyRef.collection("customTodoReceipts").document(todoId).setData([
            "actor_member_id": "parent-1",
            "subject_kind": SubjectKind.family.rawValue,
            "subject_member_id": NSNull(),
            "window_start": "2026-06-29",
            "window_end": "2026-07-05",
            "precision": Precision.week.rawValue,
            "due_at": NSNull(),
            "created_at": Timestamp(date: Date()),
            "expires_at": Timestamp(date: Date().addingTimeInterval(7 * 24 * 60 * 60))
        ])

        await repo.drainOperations(familyId: familyId)

        let operationData = try await familyRef.collection("operations").document(operation.id)
            .getDocument(source: .server).data()
        #expect(operationData?["state"] as? String == TodoMutationState.acknowledged.rawValue)
        let todo = try await familyRef.collection("todos").document(todoId)
            .getDocument(source: .server).data()
        #expect(todo?["window_start"] as? String == "2026-06-29")
        #expect(todo?["window_end"] as? String == "2026-07-05")
        #expect(todo?["precision"] as? String == Precision.week.rawValue)
        let shiftIntent = todo?["shift_intent"] as? [String: Any]
        #expect(shiftIntent?["start"] as? String == "2026-06-29")
        #expect(shiftIntent?["end"] as? String == "2026-07-05")
    }

    private func pendingTodoFields() -> [String: Any] {
        [
            "title": "Queue target",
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
            "shift_intent": ["kind": "none"],
            "sort_order": 1,
            "window_start": "2026-06-01",
            "window_end": "2026-06-08",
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
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_699_999_000)),
            "updated_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "updated_by": "fixture"
        ]
    }
}

private struct CustomTodoDrainSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
