import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository storage contract")
// swiftlint:disable:next type_body_length
struct TodoRepositoryStorageContractTests {

    @Test("custom Todo document builder writes Phase 1 storage shape")
    @MainActor func customTodoDocumentBuilderWritesPhase1StorageShape() throws {
        let repo = TodoRepository()
        let dueAt = Date(timeIntervalSince1970: 1_710_000_000)

        let data = try repo.customTodoData(
            title: "Call school",
            subjectKind: .member,
            memberId: "extended-member-1",
            guideId: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-02",
            precision: .day,
            dueAt: dueAt,
            actorMemberId: "parent-actor"
        )

        assertMemberCustomTodoDocument(data)
        let todo = try #require(repo.todoFromData(id: "custom-storage-todo", data: data))
        #expect(todo.subjectKind == .member)
        #expect(todo.subjectMemberId == "extended-member-1")
        #expect(todo.updatedBy == "parent-actor")
        #expect(todo.completedBy == nil)
        #expect(todo.activitySnapshot.subjectMemberId == "extended-member-1")
        #expect(todo.activitySnapshot.updatedBy == "parent-actor")
        try todo.persistenceContract.validatePersistence()
    }

    @Test("custom Todo document builder writes null subject member for family and undetermined subjects")
    @MainActor func customTodoDocumentBuilderWritesNullSubjectMemberForNonMemberSubjects() throws {
        let repo = TodoRepository()

        for subjectKind in [SubjectKind.family, .undetermined] {
            let data = try repo.customTodoData(
                title: "\(subjectKind.rawValue) Todo",
                subjectKind: subjectKind,
                memberId: nil,
                guideId: nil,
                windowStart: "2026-05-01",
                windowEnd: "2026-05-01",
                precision: .day,
                dueAt: nil,
                actorMemberId: "parent-actor"
            )

            #expect(data["subject_kind"] as? String == subjectKind.rawValue)
            #expect(data["subject_member_id"] is NSNull)
            let todo = try #require(repo.todoFromData(id: "\(subjectKind.rawValue)-todo", data: data))
            #expect(todo.subjectKind == subjectKind)
            #expect(todo.subjectMemberId == nil)
            try todo.persistenceContract.validatePersistence()
        }
    }

    @Test("repository custom create rejects invalid storage contracts before save")
    @MainActor func repositoryCustomCreateRejectsInvalidContractsBeforeSave() async {
        for (name, attempt) in invalidCustomCreateCases() {
            let repo = TodoRepository()
            await #expect(throws: (any Error).self, "Expected rejection for \(name)") {
                try await attempt(repo)
            }
            #expect(repo.mutationPersistenceStartedForTesting == false)
        }
    }

    @Test("repository guide create rejects invalid schedule contracts before save")
    @MainActor func repositoryGuideCreateRejectsInvalidScheduleContractsBeforeSave() async {
        var unsupportedDistance = DateComponents()
        unsupportedDistance.hour = 1
        let guide = Guide(
            id: "guide-invalid-schedule",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Invalid Guide",
            subtitle: "",
            icon: "calendar",
            items: [
                GuideItem(
                    id: "invalid-item",
                    title: "Invalid guide Todo",
                    scheduleRule: ScheduleRule(distance: unsupportedDistance),
                    sortOrder: 1,
                    taskType: .preEventCountdown
                )
            ]
        )

        let repo = TodoRepository()
        await #expect(throws: (any Error).self) {
            try await repo.createFromGuide(
                familyId: "family-1",
                guide: guide,
                memberId: "child-1",
                anchorDate: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("chain shift transaction update fields use Phase 1 storage shape")
    @MainActor func chainShiftTransactionUpdateFieldsUsePhase1StorageShape() throws {
        let repo = TodoRepository()
        let shiftedTodo = makeChainShiftStorageTodo(
            id: "chain-2",
            windowStart: "2026-05-05",
            windowEnd: "2026-05-12",
            sortOrder: 2,
            shiftIntent: .relativeOffset(DateComponents(month: 1, day: 2, weekOfYear: 1))
        )

        let data = repo.chainShiftFields(for: shiftedTodo, actorMemberId: "parent-actor")

        #expect(data["window_start"] as? String == "2026-05-05")
        #expect(data["window_end"] as? String == "2026-05-12")
        #expect(data["sort_order"] as? Int == 2)
        #expect(data["updated_by"] as? String == "parent-actor")
        #expect(data["updated_at"] != nil)
        let shiftIntent = try #require(data["shift_intent"] as? [String: Any])
        #expect(shiftIntent["kind"] as? String == "relativeOffset")
        let relativeOffset = try #require(shiftIntent["offset"] as? [String: Any])
        #expect(relativeOffset["month"] as? Int == 1)
        #expect(relativeOffset["week_of_year"] as? Int == 1)
        #expect(relativeOffset["day"] as? Int == 2)
        #expect(relativeOffset["hour"] == nil)
        #expect(data["assigned_member_id"] == nil)
        #expect(data["guide_item_id"] == nil)
        #expect(data["user_delta_days"] == nil)
        #expect(data["completed_at"] == nil)
        #expect(data["completed_by"] == nil)
        #expect(data["archived_at"] == nil)
        #expect(data["deleted_at"] == nil)
    }

    @Test("chain shift transaction activity stores complete before and after snapshots")
    @MainActor func chainShiftTransactionActivityStoresCompleteSnapshots() throws {
        let repo = TodoRepository()
        let before = [
            makeChainShiftStorageTodo(id: "chain-1", windowStart: "2026-04-01", windowEnd: "2026-04-02"),
            makeChainShiftStorageTodo(id: "chain-2", windowStart: "2026-04-03", windowEnd: "2026-04-04")
        ]
        let after = [
            makeChainShiftStorageTodo(
                id: "chain-1",
                windowStart: "2026-04-08",
                windowEnd: "2026-04-09",
                updatedBy: "parent-actor",
                shiftIntent: .relativeOffset(DateComponents(day: 7))
            ),
            makeChainShiftStorageTodo(
                id: "chain-2",
                windowStart: "2026-04-10",
                windowEnd: "2026-04-11",
                updatedBy: "parent-actor",
                shiftIntent: .relativeOffset(DateComponents(day: 7))
            )
        ]

        let data = repo.chainShiftActivityData(
            actorMemberId: "parent-actor",
            before: before,
            after: after
        )

        #expect(data["created_by"] as? String == "parent-actor")
        #expect(data["action"] as? String == TodoActivityAction.todoShifted.rawValue)
        #expect(data["target_todo_ids"] as? [String] == ["chain-1", "chain-2"])
        #expect(data["created_at"] != nil)
        let beforeSnapshots = try #require(data["before_snapshot"] as? [[String: Any]])
        let afterSnapshots = try #require(data["after_snapshot"] as? [[String: Any]])
        #expect(beforeSnapshots.count == 2)
        #expect(afterSnapshots.count == 2)
        try assertChainShiftSnapshot(beforeSnapshots[0], todoId: "chain-1", updatedBy: nil)
        try assertChainShiftSnapshot(afterSnapshots[0], todoId: "chain-1", updatedBy: "parent-actor")
        #expect(afterSnapshots.allSatisfy { $0["assigned_member_id"] == nil })
        #expect(afterSnapshots.allSatisfy { $0["guide_item_id"] == nil })
        #expect(afterSnapshots.allSatisfy { $0["user_delta_days"] == nil })
    }

    @Test("status mutation fields write actor and timestamp completion contract")
    @MainActor func statusMutationFieldsWriteActorAndTimestampContract() throws {
        let repo = TodoRepository()

        let completeFields = repo.statusToggleFields(
            currentStatus: .pending,
            actorMemberId: "parent-actor"
        )

        #expect(completeFields["status"] as? String == TodoStatus.done.rawValue)
        #expect(completeFields["updated_by"] as? String == "parent-actor")
        #expect(completeFields["updated_at"] is FieldValue)
        #expect(completeFields["completed_by"] as? String == "parent-actor")
        #expect(completeFields["completed_at"] is FieldValue)

        let completedTodo = repo.todoByApplyingFirestoreFields(
            completeFields,
            to: makeChainShiftStorageTodo(id: "complete-todo", windowStart: "2026-05-01", windowEnd: "2026-05-01")
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(completedTodo)

        let reopenFields = repo.statusToggleFields(
            currentStatus: .done,
            actorMemberId: "parent-actor"
        )

        #expect(reopenFields["status"] as? String == TodoStatus.pending.rawValue)
        #expect(reopenFields["updated_by"] as? String == "parent-actor")
        #expect(reopenFields["updated_at"] is FieldValue)
        #expect(reopenFields["completed_by"] is NSNull)
        #expect(reopenFields["completed_at"] is NSNull)
    }

    @Test("batch mutation fields normalize actor and completion timestamps")
    @MainActor func batchMutationFieldsNormalizeActorAndCompletionTimestamps() throws {
        let repo = TodoRepository()

        let doneFields = repo.normalizedBatchUpdateFields(
            ["status": TodoStatus.done.rawValue],
            actorMemberId: "batch-actor"
        )

        #expect(doneFields["status"] as? String == TodoStatus.done.rawValue)
        #expect(doneFields["updated_by"] as? String == "batch-actor")
        #expect(doneFields["updated_at"] is FieldValue)
        #expect(doneFields["completed_by"] as? String == "batch-actor")
        #expect(doneFields["completed_at"] is FieldValue)
        let doneTodo = repo.todoByApplyingFirestoreFields(
            doneFields,
            to: makeChainShiftStorageTodo(id: "done-todo", windowStart: "2026-05-01", windowEnd: "2026-05-01")
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(doneTodo)

        let pendingFields = repo.normalizedBatchUpdateFields(
            ["status": TodoStatus.pending.rawValue],
            actorMemberId: "batch-actor"
        )

        #expect(pendingFields["updated_by"] as? String == "batch-actor")
        #expect(pendingFields["updated_at"] is FieldValue)
        #expect(pendingFields["completed_by"] is NSNull)
        #expect(pendingFields["completed_at"] is NSNull)

        let nonStatusFields = repo.normalizedBatchUpdateFields(
            ["memo": "keep existing completion state"],
            actorMemberId: "batch-actor"
        )

        #expect(nonStatusFields["memo"] as? String == "keep existing completion state")
        #expect(nonStatusFields["updated_by"] as? String == "batch-actor")
        #expect(nonStatusFields["updated_at"] is FieldValue)
        #expect(nonStatusFields["completed_by"] == nil)
        #expect(nonStatusFields["completed_at"] == nil)
    }

    @Test("lifecycle transition storage fields enforce recoverable metadata")
    @MainActor func lifecycleTransitionStorageFieldsEnforceRecoverableMetadata() throws {
        let service = TodoStatusTransitionService(undoWindow: 300)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let actorMemberId = "lifecycle-actor"

        let pendingTodo = makeLifecycleStorageTodo(status: .pending)
        let archived = try service.archive(
            todo: pendingTodo,
            actorMemberId: actorMemberId,
            now: now
        )

        try assertLifecycleFields(
            archived.fields,
            status: .archived,
            updatedBy: actorMemberId,
            pendingPurgeAt: now.addingTimeInterval(30 * 24 * 60 * 60),
            previousStatus: .pending,
            clearedKeys: ["archived_at", "archived_by", "deleted_at"]
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(archived.todo)

        let restored = try service.restore(
            todo: archived.todo,
            actorMemberId: actorMemberId,
            now: now.addingTimeInterval(1)
        )

        try assertLifecycleFields(
            restored.fields,
            status: .pending,
            updatedBy: actorMemberId,
            clearedKeys: [
                "archived_at",
                "archived_by",
                "deleted_at",
                "pending_purge_at",
                "previous_status"
            ]
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(restored.todo)

        let deleted = try service.softDelete(
            todo: pendingTodo,
            actorMemberId: actorMemberId,
            now: now
        )

        try assertLifecycleFields(
            deleted.fields,
            status: .archived,
            updatedBy: actorMemberId,
            pendingPurgeAt: now.addingTimeInterval(30 * 24 * 60 * 60),
            previousStatus: .pending,
            clearedKeys: ["archived_at", "archived_by", "deleted_at"]
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(deleted.todo)

        let undone = try service.undoDelete(
            todo: deleted.todo,
            actorMemberId: actorMemberId,
            now: now.addingTimeInterval(2)
        )

        try assertLifecycleFields(
            undone.fields,
            status: .pending,
            updatedBy: actorMemberId,
            clearedKeys: [
                "archived_at",
                "archived_by",
                "deleted_at",
                "pending_purge_at",
                "previous_status"
            ]
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(undone.todo)
    }

    private func assertMemberCustomTodoDocument(_ data: [String: Any]) {
        #expect(data["title"] as? String == "Call school")
        #expect(data["subject_kind"] as? String == SubjectKind.member.rawValue)
        #expect(data["subject_member_id"] as? String == "extended-member-1")
        #expect(data["guide_id"] is NSNull)
        #expect(data["source_guide_id"] is NSNull)
        #expect(data["source_guide_item_id"] is NSNull)
        #expect(data["subscription_id"] is NSNull)
        #expect(data["anchor_ref"] is NSNull)
        #expect(data["anchor_offset"] is NSNull)
        #expect(data["schedule_rule"] is NSNull)
        #expect(data["sort_order"] as? Int == Int.max)
        #expect(data["window_start"] as? String == "2026-05-01")
        #expect(data["window_end"] as? String == "2026-05-02")
        #expect(data["precision"] as? String == Precision.day.rawValue)
        #expect(data["status"] as? String == TodoStatus.pending.rawValue)
        #expect(data["due_at"] is Timestamp)
        #expect(data["completed_at"] is NSNull)
        #expect(data["archived_at"] is NSNull)
        #expect(data["archived_by"] is NSNull)
        #expect(data["deleted_at"] is NSNull)
        #expect(data["pending_purge_at"] is NSNull)
        #expect(data["previous_status"] is NSNull)
        #expect(data["updated_by"] as? String == "parent-actor")
        #expect(data["completed_by"] is NSNull)
        #expect(data["assigned_member_id"] == nil)
        #expect(data["guide_item_id"] == nil)
        #expect(data["user_delta_days"] == nil)
        #expect(data["created_at"] != nil)
        #expect(data["updated_at"] != nil)
    }

    private func invalidCustomCreateCases() -> [(String, @MainActor (TodoRepository) async throws -> Void)] {
        [
            ("blank family id", customCreateAttempt(familyId: " ")),
            ("member subject without member", customCreateAttempt(memberIds: [])),
            ("family subject with member", customCreateAttempt(memberIds: ["child-1"], subjectKind: .family)),
            ("time-bearing start date", customCreateAttempt(windowStart: "2026-05-01T12:00:00Z")),
            ("start after end", customCreateAttempt(windowStart: "2026-05-02"))
        ]
    }

    private func customCreateAttempt(
        familyId: String = "family-1",
        memberIds: [String] = ["child-1"],
        subjectKind: SubjectKind = .member,
        windowStart: String = "2026-05-01"
    ) -> @MainActor (TodoRepository) async throws -> Void {
        { repo in
            try await repo.createCustomTodos(
                familyId: familyId,
                title: "Invalid",
                memberIds: memberIds,
                subjectKind: subjectKind,
                guideId: nil,
                windowStart: windowStart,
                windowEnd: "2026-05-01",
                precision: .day,
                dueAt: nil,
                actorMemberId: "parent-actor"
            )
        }
    }

    private func makeChainShiftStorageTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        sortOrder: Int = 1,
        updatedBy: String? = nil,
        shiftIntent: ShiftIntent = .none
    ) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            subscriptionId: "subscription-1",
            title: "Chain Todo \(id)",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "child-1",
            scheduleRule: ScheduleRule(distance: DateComponents(day: sortOrder)),
            shiftIntent: shiftIntent,
            guideVersion: 1,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            updatedBy: updatedBy,
            completedBy: nil,
            completedAt: nil,
            taskType: .preEventCountdown,
            createdAt: nil
        )
    }

    private func makeLifecycleStorageTodo(status: TodoStatus) -> Todo {
        Todo(
            id: "lifecycle-storage-todo",
            guideId: nil,
            subscriptionId: nil,
            title: "Lifecycle storage Todo",
            subjectKindOverride: .family,
            subjectMemberIdOverride: nil,
            scheduleRule: nil,
            shiftIntent: .none,
            guideVersion: nil,
            sortOrder: Int.max,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            updatedBy: "seed-actor",
            completedBy: nil,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private func assertLifecycleFields(
        _ fields: [String: Any],
        status: TodoStatus,
        updatedBy: String,
        archivedAt: Date? = nil,
        archivedBy: String? = nil,
        deletedAt: Date? = nil,
        pendingPurgeAt: Date? = nil,
        previousStatus: TodoStatus? = nil,
        clearedKeys: [String] = []
    ) throws {
        #expect(fields["status"] as? String == status.rawValue)
        #expect(fields["updated_by"] as? String == updatedBy)
        #expect(fields["updated_at"] is Date)
        try assertDateField(fields, key: "archived_at", expected: archivedAt)
        #expect(fields["archived_by"] as? String == archivedBy)
        try assertDateField(fields, key: "deleted_at", expected: deletedAt)
        try assertDateField(fields, key: "pending_purge_at", expected: pendingPurgeAt)
        #expect(fields["previous_status"] as? String == previousStatus?.rawValue)

        for key in clearedKeys {
            #expect(fields[key] is NSNull, "Expected \(key) to be explicitly cleared")
        }
    }

    private func assertDateField(
        _ fields: [String: Any],
        key: String,
        expected: Date?
    ) throws {
        guard let expected else { return }
        let actual = try #require(fields[key] as? Date)
        #expect(actual == expected)
    }

    private func assertChainShiftSnapshot(
        _ snapshot: [String: Any],
        todoId: String,
        updatedBy: String?
    ) throws {
        #expect(snapshot["todo_id"] as? String == todoId)
        #expect(snapshot["title"] as? String == "Chain Todo \(todoId)")
        #expect(snapshot["status"] as? String == TodoStatus.pending.rawValue)
        #expect(snapshot["window_start"] is String)
        #expect(snapshot["window_end"] is String)
        #expect(snapshot["precision"] as? String == Precision.day.rawValue)
        #expect(snapshot["subject_kind"] as? String == SubjectKind.member.rawValue)
        #expect(snapshot["subject_member_id"] as? String == "child-1")
        #expect(snapshot["guide_id"] as? String == "guide-1")
        #expect(snapshot["guide_version"] as? Int == 1)
        #expect(snapshot["subscription_id"] as? String == "subscription-1")
        #expect(snapshot["updated_by"] as? String == updatedBy)
        #expect(snapshot["completed_by"] is NSNull)
        #expect(snapshot["completed_at"] is NSNull)
        let shiftIntent = try #require(snapshot["shift_intent"] as? [String: Any])
        #expect(shiftIntent["kind"] is String)
    }
}
