import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Custom todo drain queue progression", .serialized, .tags(.integration), .todoCreatorScan)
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
        let family = try await AuthenticatedFamilyFixture.make(prefix: "integ-custom-drain")
        defer { family.signOut() }
        let familyId = family.familyId
        let fixture = try ProjectionFixtureSupport(familyId: familyId)
        try await fixture.patch("todos", "todo-1", pendingTodoFields())

        // A late week drain is sent as the picked week (SR-073); the emulated server refuses it as past.
        let repo = TodoRepository(lifecycleAPI: TodoLifecycleAPIClientRepository(clock: .device))
        repo.operationActorUIDProvider = { family.uid }

        let weekPayload = TodoCustomTodoCreatePayload(
            title: "Stale week",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-07-06",
            windowEnd: "2026-07-12",
            precision: .week,
            dueAt: nil,
            actorMemberId: family.parentMemberId,
            selection: TodoDateSelection(kind: .thisWeek),
            today: "2026-07-06",
            firstWeekday: 1
        )
        let weekOperation = TodoMutationOperation(
            id: "operation-a-stale-week",
            familyId: familyId,
            actorUID: family.uid,
            payload: .customTodoCreate(weekPayload),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let archiveOperation = TodoMutationOperation(
            id: "operation-b-archive",
            familyId: familyId,
            todoId: "todo-1",
            payload: .archiveTodo(TodoLifecyclePayload(
                todoId: "todo-1",
                actorMemberId: family.parentMemberId,
                expectedUpdatedAt: Date(timeIntervalSince1970: 1_700_000_100)
            )),
            expectedUpdatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            actorUID: family.uid,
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

    @Test("a custom todo whose picked week already ended is rejected as past, not as an invalid request")
    @MainActor func endedPickedWeekIsRejectedAsPast() async throws {
        let family = try await AuthenticatedFamilyFixture.make(prefix: "integ-custom-past-week")
        defer { family.signOut() }
        let repo = TodoRepository(lifecycleAPI: TodoLifecycleAPIClientRepository(clock: .device))
        repo.operationActorUIDProvider = { family.uid }
        // 2026-07-05 is a Sunday and firstWeekday 1 is Sunday, so the server accepts the week's
        // shape and refuses it only because it ended before the drain day.
        let weekPayload = TodoCustomTodoCreatePayload(
            title: "Ended week",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-07-05",
            windowEnd: "2026-07-11",
            precision: .week,
            dueAt: nil,
            actorMemberId: family.parentMemberId,
            selection: TodoDateSelection(kind: .thisWeek),
            today: "2026-07-05",
            firstWeekday: 1
        )
        let operation = TodoMutationOperation(
            id: "operation-ended-week",
            familyId: family.familyId,
            actorUID: family.uid,
            payload: .customTodoCreate(weekPayload),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let familyRef = UserRepository.firestoreDB.collection("family").document(family.familyId)
        try await familyRef.collection("operations").document(operation.id)
            .setData(TodoRepository.operationDocumentData(operation))

        await repo.drainOperations(familyId: family.familyId)

        let data = try await familyRef.collection("operations").document(operation.id)
            .getDocument(source: .server).data()
        #expect(data?["state"] as? String == TodoMutationState.rejected.rawValue)
        #expect(data?["last_error_code"] as? String == TodoMutationErrorCode.scheduleInPast.rawValue)
    }

    @Test("a queued custom todo with a usable receipt writes its window without the resolver")
    @MainActor func usableReceiptSkipsTheResolver() async throws {
        let family = try await AuthenticatedFamilyFixture.make(prefix: "integ-custom-receipt")
        defer { family.signOut() }
        let familyId = family.familyId
        let fixture = try ProjectionFixtureSupport(familyId: familyId)

        let repo = TodoRepository()
        repo.operationActorUIDProvider = { family.uid }
        let weekPayload = TodoCustomTodoCreatePayload(
            title: "Receipt week",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-06-29",
            windowEnd: "2026-07-05",
            precision: .week,
            dueAt: nil,
            actorMemberId: family.parentMemberId,
            selection: TodoDateSelection(kind: .thisWeek),
            today: "2026-07-06",
            firstWeekday: 1
        )
        let operation = TodoMutationOperation(
            id: "operation-receipt-week",
            familyId: familyId,
            actorUID: family.uid,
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
        // The lifecycle API writes receipts and Rules deny client writes, so the fixture writes it as admin.
        try await fixture.patch("customTodoReceipts", todoId, [
            "actor_member_id": family.parentMemberId,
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
