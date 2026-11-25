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
    }
    /// lifecycle-shift wrote `anchor_offset: {}` for a pinned shift intent.
    /// An empty map means "no offset", so the document must stay readable; dropping
    /// it hides the committed Todo and leaves only the create-operation projection.
    @Test("an empty anchor_offset map decodes as no offset instead of a malformed document")
    @MainActor func emptyAnchorOffsetDecodesAsNoOffset() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "custom-04a841db8f6e739412be59c7228b396ca2ecfe4e", data: todoData([
            "window_start": "2026-12-01",
            "window_end": "2026-12-10",
            "precision": Precision.monthPortion.rawValue,
            "anchor_offset": [:],
            "shift_intent": [
                "kind": "pinned",
                "start": "2026-12-01",
                "end": "2026-12-10",
                "precision": Precision.monthPortion.rawValue
            ],
            "updated_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000))
        ])))

        #expect(todo.windowStart == "2026-12-01")
        #expect(todo.updatedAt != nil)
        #expect(todo.anchorOffset == nil)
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
    }

    @Test("Todo decoding treats missing audit actor metadata as nil")
    @MainActor func todoDecodingAllowsMissingAuditActorMetadata() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-missing-audit", data: todoData()))

        #expect(todo.updatedBy == nil)
        #expect(todo.completedBy == nil)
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
            activeGenerationBySubscription: ["sub-1": ActiveGuideGeneration(operationId: "op-1", version: 1)]
        )
        #expect(staged.map(\.id) == ["old"])
        #expect(repo.projectedTodos(
            documents: [("addition", addition)],
            activeGenerationBySubscription: [:]
        ).isEmpty)
        #expect(repo.projectedTodos(
            documents: [("old", old)],
            activeGenerationBySubscription: ["sub-1": ActiveGuideGeneration(operationId: "op-1", version: 1)],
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
            activeGenerationBySubscription: ["sub-1": ActiveGuideGeneration(operationId: "op-2", version: 2)]
        )
        #expect(flipped.map(\.id) == ["candidate", "old"])
        #expect(flipped.map(\.title) == ["New", "Old replacement"])
    }

    private func r1DoneTodo() -> [String: Any] {
        todoData([
            "subscription_id": "sub-1",
            "title": "Update v1",
            "status": TodoStatus.done.rawValue,
            "pending_generation": NSNull()
        ])
    }

    @Test("R1: a done Todo the upgrade skipped is shown under the new active operation")
    @MainActor func doneTodoSkippedByUpgradeIsShown() throws {
        let repo = TodoRepository()
        let rows = repo.projectedTodos(
            documents: [("done", r1DoneTodo())],
            activeGenerationBySubscription: ["sub-1": ActiveGuideGeneration(operationId: "op-r1", version: 2)]
        )
        let done = try #require(rows.first)
        #expect(rows.count == 1)
        #expect(done.title == "Update v1")
        #expect(done.status == .done)
    }

    @Test("R1: a stage of the active operation with a status-less payload hides the Todo")
    @MainActor func activeOperationStageWithoutStatusHidesTodo() {
        let repo = TodoRepository()
        let stage: [String: Any] = [
            "operation_id": "op-r1", "version": 2, "status": "hidden",
            "payload": [
                "title": "Update v2", "task_type": "deadline", "sort_order": 1,
                "window_start": "2027-01-14", "window_end": "2027-01-20",
                "precision": Precision.week.rawValue, "guide_version": 2, "guide_hash": "v2"
            ]
        ]
        #expect(repo.projectedTodos(
            documents: [("done", r1DoneTodo().merging(["pending_generation": stage]) { _, new in new })],
            activeGenerationBySubscription: ["sub-1": ActiveGuideGeneration(operationId: "op-r1", version: 2)]
        ).isEmpty)
    }

    @Test("#104: a done Todo an earlier upgrade stamped stays visible after the next upgrade")
    @MainActor func doneTodoStampedByEarlierUpgradeIsShown() throws {
        let repo = TodoRepository()
        let done = r1DoneTodo().merging([
            "generation_operation_id": "op-1",
            "guide_version": 2
        ]) { _, new in new }
        let rows = repo.projectedTodos(
            documents: [("done", done)],
            activeGenerationBySubscription: ["sub-1": ActiveGuideGeneration(operationId: "op-2", version: 3)]
        )
        let shown = try #require(rows.first)
        #expect(rows.count == 1)
        #expect(shown.status == .done)
        #expect(shown.title == "Update v1")
    }

    @Test("#104: a Todo a not yet active upgrade already committed stays hidden")
    @MainActor func todoCommittedByNewerOperationIsHidden() {
        let repo = TodoRepository()
        let committedAhead = todoData([
            "subscription_id": "sub-1",
            "title": "Update v3",
            "generation_operation_id": "op-3",
            "guide_version": 3,
            "pending_generation": NSNull()
        ])
        #expect(repo.projectedTodos(
            documents: [("ahead", committedAhead)],
            activeGenerationBySubscription: ["sub-1": ActiveGuideGeneration(operationId: "op-2", version: 2)]
        ).isEmpty)
    }

    @Test("#104: an unstamped Todo newer than the active generation stays visible")
    @MainActor func unstampedNewerTodoIsShown() throws {
        let repo = TodoRepository()
        let readded = todoData([
            "subscription_id": "sub-1",
            "title": "Re-added v3",
            "guide_version": 3,
            "pending_generation": NSNull()
        ])
        let rows = repo.projectedTodos(
            documents: [("readded", readded)],
            activeGenerationBySubscription: ["sub-1": ActiveGuideGeneration(operationId: "op-2", version: 2)]
        )
        #expect(rows.map(\.title) == ["Re-added v3"])
    }

    @Test("Legacy and custom Todos pass through generation projection")
    @MainActor func legacyAndCustomProjection() {
        let repo = TodoRepository()
        let rows = repo.projectedTodos(
            documents: [
                ("legacy", todoData()),
                ("custom", todoData(["title": "Custom"]))
            ],
            activeGenerationBySubscription: [:]
        )
        #expect(rows.map(\.id) == ["custom", "legacy"])
    }

}
