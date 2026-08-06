import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

@Suite("TodoRepository mapping")
struct TodoRepositoryMappingTests {

    private func todoData(_ overrides: [String: Any] = [:]) -> [String: Any] {
        var data: [String: Any] = [
            "title": "Decoded Todo",
            "window_start": "2026-05-01",
            "window_end": "2026-05-03",
            "precision": Precision.week.rawValue,
            "status": TodoStatus.pending.rawValue,
            "shift_intent": ["kind": "none"],
            "sort_order": 7
        ]
        overrides.forEach { key, value in
            data[key] = value
        }
        return data
    }

    @Test("Todo decoding ignores legacy assignee, guide-item, and day-delta fields while mapping audit actors")
    @MainActor func todoDecodingIgnoresLegacyFields() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-legacy", data: todoData([
            "guide_id": "guide-1",
            "guide_item_id": "legacy-item",
            "source_guide_item_id": "source-item",
            "assigned_member_id": "legacy-member",
            "user_delta_days": 42,
            "subscription_id": "sub-1",
            "updated_by": "member-updater",
            "completed_by": "member-completer"
        ])))

        #expect(todo.subjectKind == .family)
        #expect(todo.subjectMemberId == nil)
        #expect(todo.persistenceContract.subscriptionId == "sub-1")
        #expect(todo.persistenceContract.shiftIntent == .unchanged)
        #expect(todo.renderIdentity == "todo-legacy|2026-05-01|2026-05-03|7|pending")
        #expect(todo.updatedBy == "member-updater")
        #expect(todo.completedBy == "member-completer")
        #expect(todo.activitySnapshot.updatedBy == "member-updater")
        #expect(todo.activitySnapshot.completedBy == "member-completer")
    }
    @Test("Todo repository decodes legacy ShiftIntent kind none as unchanged")
    @MainActor func todoRepositoryDecodesLegacyShiftIntentNoneAsUnchanged() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(
            id: "todo-legacy-shift-intent",
            data: todoData(["shift_intent": ["kind": "none"]])
        ))

        #expect(todo.persistenceContract.shiftIntent == .unchanged)
    }

    @Test("Todo decoding maps persisted audit actor metadata")
    @MainActor func todoDecodingMapsAuditActorMetadata() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-audit", data: todoData([
            "updated_by": "member-updater",
            "completed_by": "member-completer"
        ])))

        #expect(todo.updatedBy == "member-updater")
        #expect(todo.completedBy == "member-completer")
        #expect(todo.activitySnapshot.updatedBy == "member-updater")
        #expect(todo.activitySnapshot.completedBy == "member-completer")
    }

    @Test("Todo decoding treats missing audit actor metadata as nil")
    @MainActor func todoDecodingAllowsMissingAuditActorMetadata() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-missing-audit", data: todoData()))

        #expect(todo.updatedBy == nil)
        #expect(todo.completedBy == nil)
        #expect(todo.activitySnapshot.updatedBy == nil)
        #expect(todo.activitySnapshot.completedBy == nil)
    }

    @Test("Todo decoding treats cleared audit actor metadata as nil")
    @MainActor func todoDecodingAllowsClearedAuditActorMetadata() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-cleared-audit", data: todoData([
            "updated_by": NSNull(),
            "completed_by": NSNull()
        ])))

        #expect(todo.updatedBy == nil)
        #expect(todo.completedBy == nil)
        #expect(todo.activitySnapshot.updatedBy == nil)
        #expect(todo.activitySnapshot.completedBy == nil)
    }

    @Test("Todo decoding rejects malformed present optional metadata")
    @MainActor func malformedOptionalMetadataIsRejected() {
        let repo = TodoRepository()
        for overrides: [String: Any] in [
            ["updated_by": 42],
            ["completed_by": ["member"]],
            ["updated_at": "2026-05-01"],
            ["subject_kind": "unknown"],
            ["task_type": 7],
            ["anchor_ref": ["member_id": "legacy", "kind": "birth_date"]]
        ] {
            #expect(repo.todoFromData(id: "malformed", data: todoData(overrides)) == nil)
        }
    }

    @Test("Todo mapper uses canonical subject and anchor fields without legacy fallback")
    @MainActor func todoProjectionUsesCanonicalSubjectFieldsOnly() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-subject", data: todoData([
            "guide_id": "guide-1",
            "subscription_id": "sub-1",
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": "subject-member",
            "assigned_member_id": "legacy-member",
            "anchor_ref": [
                "owner_member_id": "subject-member",
                "kind": AnchorKind.birthDate.rawValue
            ],
            "shift_intent": [
                "kind": "pinned",
                "start": "2026-05-01",
                "end": "2026-05-03",
                "precision": Precision.week.rawValue
            ]
        ])))

        #expect(todo.subjectKind == .member)
        #expect(todo.subjectMemberId == "subject-member")
        #expect(todo.persistenceContract.anchorRef?.ownerMemberId == "subject-member")
        #expect(todo.activitySnapshot.subjectMemberId == "subject-member")
        try todo.persistenceContract.validatePersistence()
    }
    @Test("Guide generation projection is atomic and deterministic")
    @MainActor func guideGenerationProjection() throws {
        let repo = TodoRepository()
        let old = todoData(["subscription_id": "sub-1", "title": "Old", "window_start": "2026-05-02"])
        let candidate = todoData(["subscription_id": "sub-1", "title": "New", "window_start": "2026-05-01"])
        let addition: [String: Any] = [
            "subscription_id": "sub-1",
            "pending_generation": [
                "operation_id": "op-2", "version": 2, "status": "hidden",
                "payload": todoData(["title": "Added", "window_start": "2026-05-03"])
            ]
        ]
        let staged = repo.projectedTodos(
            documents: [("old", old), ("addition", addition)],
            activeOperationBySubscription: ["sub-1": "op-1"]
        )
        #expect(staged.map(\.id) == ["old"])
        #expect(repo.projectedTodos(
            documents: [("addition", addition)],
            activeOperationBySubscription: [:]
        ).isEmpty)
        #expect(repo.projectedTodos(
            documents: [("old", old)],
            activeOperationBySubscription: ["sub-1": "op-1"],
            inactiveSubscriptionIds: ["sub-1"]
        ).isEmpty)

        let flipped = repo.projectedTodos(
            documents: [
                ("old", old.merging(["pending_generation": [
                    "operation_id": "op-2", "version": 2, "status": "hidden",
                    "payload": todoData(["title": "Old replacement", "window_start": "2026-05-02"])
                ]]) { _, new in new }),
                ("candidate", candidate.merging(["pending_generation": [
                    "operation_id": "op-2", "version": 2, "status": "hidden",
                    "payload": todoData(["title": "New", "window_start": "2026-05-01"])
                ]]) { _, new in new })
            ],
            activeOperationBySubscription: ["sub-1": "op-2"]
        )
        #expect(flipped.map(\.id) == ["candidate", "old"])
        #expect(flipped.map(\.title) == ["New", "Old replacement"])
    }

    @Test("Legacy and custom Todos pass through generation projection")
    @MainActor func legacyAndCustomProjection() {
        let repo = TodoRepository()
        let rows = repo.projectedTodos(
            documents: [
                ("legacy", todoData()),
                ("custom", todoData(["title": "Custom"]))
            ],
            activeOperationBySubscription: [:]
        )
        #expect(rows.map(\.id) == ["custom", "legacy"])
    }
    @Test("Activity reader accepts legacy and Round 5 identity, action, and snapshot aliases")
    @MainActor func activityReaderCompatibility() throws {
        let repo = TodoRepository()
        let timestamp = Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000))
        let snapshot: [String: Any] = [
            "id": "legacy-snapshot-id",
            "title": "Snapshot",
            "status": TodoStatus.pending.rawValue,
            "window_start": "2026-05-01",
            "window_end": "2026-05-03",
            "precision": Precision.week.rawValue,
            "shift_intent": ["kind": "none"],
            "subject_kind": SubjectKind.family.rawValue
        ]

        let legacy = try #require(repo.activityFromData(id: "legacy", data: [
            "action": ".todoDone",
            "created_by": "legacy-member",
            "target_todo_ids": ["legacy-snapshot-id"],
            "before_snapshot": [snapshot],
            "after_snapshot": [],
            "created_at": timestamp,
            "unknown_additive_field": ["preserved": true]
        ]))
        #expect(legacy.actorMemberId == "legacy-member")
        #expect(legacy.action == .todoDone)
        #expect(legacy.beforeSnapshot.first?.todoId == "legacy-snapshot-id")

        var transitionSnapshot = snapshot
        transitionSnapshot["todo_id"] = "canonical-snapshot-id"
        let transition = try #require(repo.activityFromData(id: "transition", data: [
            "action": "todoCompleted",
            "created_by": "legacy-member",
            "actor_member_id": "current-member",
            "actor_name": "Current Member",
            "target_todo_ids": ["canonical-snapshot-id"],
            "before_snapshot": [],
            "after_snapshot": [transitionSnapshot],
            "created_at": timestamp
        ]))
        #expect(transition.actorMemberId == "current-member")
        #expect(transition.action == .todoDone)
        #expect(transition.afterSnapshot.first?.todoId == "canonical-snapshot-id")
    }

    @Test("Activity reader retains empty subscription snapshots")
    @MainActor func activityReaderRetainsEmptySubscriptionSnapshots() throws {
        let activity = try #require(TodoRepository().activityFromData(id: "subscription", data: [
            "action": ".subscriptionSubscribed",
            "actor_member_id": "member",
            "actor_name": "Member",
            "target_todo_ids": [],
            "before_snapshot": [],
            "after_snapshot": [],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000))
        ]))
        #expect(activity.actorMemberId == "member")
        #expect(activity.beforeSnapshot.isEmpty)
        #expect(activity.afterSnapshot.isEmpty)
    }
}
