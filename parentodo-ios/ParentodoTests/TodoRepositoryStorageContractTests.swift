import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository storage contract")
struct TodoRepositoryStorageContractTests {

    @Test("Activity action aliases accepted by Rules remain readable")
    func activityActionAliasesRemainReadable() {
        let aliases: [(String, TodoActivityAction)] = [
            ("todoCreated", .todoCreated),
            (".todoShiftedSolo", .todoShifted),
            ("todoShiftedChain", .todoShifted),
            (".guideMigrationApplied", .guideUpgradeApplied),
            ("subscriptionSubscribed", .subscriptionSubscribed),
            ("memberAnchorRecalculated", .memberAnchorRecalculated),
        ]

        for (wireValue, expected) in aliases {
            #expect(TodoActivityAction(rawValue: wireValue) == expected)
        }
    }

    @Test("custom Todo creation does not fall back to client Firestore writes")
    @MainActor func customTodoCreationRequiresServerLifecycleTransport() async {
        let request = TodoCustomTodoRequest(
            title: "Server-created Todo",
            memberIds: ["child-1"],
            subjectKind: .member,
            guideId: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-actor"
        )
        let repo = TodoRepository()
        repo.operationActorUIDProvider = { "test-uid" }

        do {
            _ = try await repo.createCustomTodos(familyId: "family-1", request: request)
            #expect(Bool(false), "Expected missing lifecycle transport to be rejected")
        } catch {
            guard let mutationError = error as? TodoRepositoryMutationError else {
                #expect(Bool(false), "Expected storeUnavailable, got \(error)")
                return
            }
            if case .storeUnavailable = mutationError {
                // Valid requests reach the transport guard and do not fall back to Firestore.
            } else {
                #expect(Bool(false), "Expected storeUnavailable, got \(error)")
            }
        }
    }
    @Test("unchanged ShiftIntent preserves the legacy Firestore wire value")
    func unchangedShiftIntentEncodesAsLegacyNone() {
        let fields = TodoRepository.encodeShiftIntentForTransaction(.unchanged)

        #expect(fields["kind"] as? String == "none")
        #expect(fields.count == 1)
    }


    @Test("custom Todo request validation rejects invalid inputs before server transport")
    @MainActor func customTodoRequestValidationRejectsInvalidInputsBeforeTransport() async {
        for (name, familyId, request, expectedMessage) in invalidCustomCreateRequests() {
            let repo = TodoRepository()
            do {
                _ = try await repo.createCustomTodos(familyId: familyId, request: request)
                #expect(Bool(false), "Expected validation rejection for \(name)")
            } catch {
                let validationError = error as NSError
                #expect(validationError.domain == "TodoCreateMutationValidator")
                #expect(validationError.code == 1)
                #expect(
                    validationError.localizedDescription == expectedMessage,
                    "Expected validation error for \(name), got \(validationError.localizedDescription)"
                )
            }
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
        do {
            try await repo.createFromGuide(
                familyId: "family-1",
                guide: guide,
                memberId: "child-1",
                anchorDate: Date(),
                actorMemberId: "parent-1"
            )
            #expect(Bool(false), "Expected guide validation rejection")
        } catch {
            #expect(
                error.localizedDescription
                    == "scheduleRule.distance uses unsupported schedule fields: hour.",
                "Expected guide schedule validation before storeUnavailable, got \(error)"
            )
        }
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

    @Test("live activity parsing enforces canonical actor and drops invalid snapshots")
    @MainActor func liveActivityParsingRejectsInvalidActivitiesAndDropsInvalidSnapshots() throws {
        let repo = TodoRepository()
        let required: [String: Any] = [
            "action": TodoActivityAction.todoDone.rawValue,
            "created_by": "canonical-actor",
            "target_todo_ids": ["todo-1"],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 100))
        ]

        for key in ["action", "created_by", "target_todo_ids", "created_at"] {
            var missing = required
            missing.removeValue(forKey: key)
            #expect(repo.activityFromData(id: "missing-\(key)", data: missing) == nil)
        }
        var invalidAction = required
        invalidAction["action"] = "not-a-real-action"
        #expect(repo.activityFromData(id: "invalid-action", data: invalidAction) == nil)

        var malformedSnapshot = required
        malformedSnapshot["before_snapshot"] = [[
            "todo_id": "todo-1",
            "title": "Incomplete",
            "status": TodoStatus.pending.rawValue
        ]]
        let parsed = try #require(repo.activityFromData(id: "valid-activity", data: malformedSnapshot))
        #expect(parsed.targetTodoIds == ["todo-1"])
        #expect(parsed.beforeSnapshot.isEmpty)
    }

    @Test("activity parsing supports legacy actor alias and prefers transition actor identity")
    @MainActor func activityParsingSupportsTransitionActorFields() throws {
        let repo = TodoRepository()
        let base: [String: Any] = [
            "action": TodoActivityAction.todoDone.rawValue,
            "target_todo_ids": ["todo-1"],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 100))
        ]

        var emptyCanonical = base
        emptyCanonical["created_by"] = ""
        #expect(repo.activityFromData(id: "empty-canonical", data: emptyCanonical) == nil)

        var aliasOnly = base
        aliasOnly["actor_member_id"] = "legacy-actor"
        #expect(try #require(repo.activityFromData(id: "alias-only", data: aliasOnly)).actorMemberId == "legacy-actor")

        var nonStringCanonical = base
        nonStringCanonical["created_by"] = 42
        #expect(repo.activityFromData(id: "non-string-canonical", data: nonStringCanonical) == nil)

        var conflicting = base
        conflicting["created_by"] = "canonical-actor"
        conflicting["actor_member_id"] = "legacy-actor"
        #expect(try #require(repo.activityFromData(id: "conflicting-actors", data: conflicting)).actorMemberId == "legacy-actor")

        var duplicatedAlias = base
        duplicatedAlias["created_by"] = "canonical-actor"
        duplicatedAlias["actor_member_id"] = "canonical-actor"
        #expect(try #require(repo.activityFromData(id: "duplicated-alias", data: duplicatedAlias)).actorMemberId == "canonical-actor")
    }
    @Test("activity mapping preserves actor snapshots and recalculation progress")
    @MainActor func activityMappingPreservesActorSnapshotAndRecalculationProgress() throws {
        let repo = TodoRepository()
        let activity = try #require(repo.activityFromData(id: "recalculation", data: [
            "action": TodoActivityAction.memberAnchorRecalculated.rawValue,
            "created_by": "system",
            "actor_name": "Persisted System Name",
            "target_todo_ids": [],
            "before_snapshot": [],
            "after_snapshot": [],
            "summary": [
                "target_count": 5,
                "changed": 2,
                "noop": 1,
                "skipped": 2
            ],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 100))
        ]))

        #expect(activity.actorMemberId == nil)
        #expect(activity.actorName == "Persisted System Name")
        #expect(activity.recalculationSummary == TodoActivityRecalculationSummary(
            targetCount: 5,
            changedCount: 2,
            noopCount: 1,
            skippedCount: 2
        ))

        let legacy = try #require(repo.activityFromData(id: "legacy", data: [
            "action": TodoActivityAction.todoDone.rawValue,
            "created_by": "legacy-member",
            "target_todo_ids": [],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 100))
        ]))
        #expect(legacy.actorName == nil)
        #expect(legacy.actorMemberId == "legacy-member")
    }

    @Test("REQ-005 operation payload codecs round-trip every closed operation kind")
    func req005OperationPayloadCodecsRoundTripEveryClosedOperationKind() throws {
        let payloads = operationPayloadFixtures()
        #expect(Set(payloads.map(\.kind)) == Set(TodoMutationKind.allCases))

        for payload in payloads {
            #expect(payload.isValid, "Fixture for \(payload.kind.rawValue) must be valid")
            let decoded = try #require(
                TodoMutationOperationPayloadDecoder.payload(
                    type: payload.kind,
                    data: TodoMutationOperationPayloadEncoder.data(from: payload),
                    actorMemberId: payload.actorMemberId ?? "parent-actor"
                )
            )
            #expect(decoded == payload, "Expected \(payload.kind.rawValue) payload to round-trip")
        }
    }

    @Test("REQ-005 operation payload decoder rejects missing, invalid, and wrong-type fields")
    func req005OperationPayloadDecoderRejectsMalformedFields() throws {
        let payloads = operationPayloadFixtures()

        let guideCreate = try #require(payloads.first { $0.kind == .guideCreate })
        var missingGuideTodos = TodoMutationOperationPayloadEncoder.data(from: guideCreate)
        missingGuideTodos.removeValue(forKey: "todo_creates")
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .guideCreate,
                data: missingGuideTodos,
                actorMemberId: "parent-actor"
            ) == nil
        )

        var wrongGuideTaskType = TodoMutationOperationPayloadEncoder.data(from: guideCreate)
        var guideTodos = try #require(wrongGuideTaskType["todo_creates"] as? [[String: Any]])
        guideTodos[0]["task_type"] = 42
        wrongGuideTaskType["todo_creates"] = guideTodos
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .guideCreate,
                data: wrongGuideTaskType,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let statusTransition = try #require(payloads.first { $0.kind == .statusTransition })
        var invalidStatus = TodoMutationOperationPayloadEncoder.data(from: statusTransition)
        invalidStatus["to"] = "not-a-status"
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .statusTransition,
                data: invalidStatus,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let scheduleShift = try #require(payloads.first { $0.kind == .scheduleShift })
        var wrongScheduleTimestamp = TodoMutationOperationPayloadEncoder.data(from: scheduleShift)
        let expectedUpdates: [String: Any] = [
            "todo-shift": Date(timeIntervalSince1970: 1_800_000_001),
            "todo-related": Timestamp(date: Date(timeIntervalSince1970: 1_800_000_001))
        ]
        wrongScheduleTimestamp["expected_updated_at_by_todo_id"] = expectedUpdates
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .scheduleShift,
                data: wrongScheduleTimestamp,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let customTodoCreate = try #require(payloads.first { $0.kind == .customTodoCreate })
        var wrongCustomGuideId = TodoMutationOperationPayloadEncoder.data(from: customTodoCreate)
        wrongCustomGuideId["guide_id"] = 1
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .customTodoCreate,
                data: wrongCustomGuideId,
                actorMemberId: "parent-actor"
            ) == nil
        )

        var wrongCustomDueAt = TodoMutationOperationPayloadEncoder.data(from: customTodoCreate)
        wrongCustomDueAt["due_at"] = "not-a-timestamp"
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .customTodoCreate,
                data: wrongCustomDueAt,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let archiveTodo = try #require(payloads.first { $0.kind == .archiveTodo })
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .archiveTodo,
                data: TodoMutationOperationPayloadEncoder.data(from: archiveTodo),
                actorMemberId: "different-member"
            ) == nil
        )

        let guideUnsubscribe = try #require(payloads.first { $0.kind == .guideUnsubscribe })
        var missingGuideVersion = TodoMutationOperationPayloadEncoder.data(from: guideUnsubscribe)
        missingGuideVersion.removeValue(forKey: "guide_version")
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .guideUnsubscribe,
                data: missingGuideVersion,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let guideUpgrade = try #require(payloads.first { $0.kind == .guideUpgrade })
        var wrongUpgradeVersion = TodoMutationOperationPayloadEncoder.data(from: guideUpgrade)
        wrongUpgradeVersion["to_version"] = "2"
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .guideUpgrade,
                data: wrongUpgradeVersion,
                actorMemberId: "parent-actor"
            ) == nil
        )
    }

    private func operationPayloadFixtures() -> [TodoMutationPayload] {
        let actorMemberId = "parent-actor"
        let expectedUpdatedAt = Date(timeIntervalSince1970: 1_800_000_000)
        var offset = DateComponents()
        offset.year = 1
        offset.month = 2
        offset.weekOfYear = 3
        offset.day = 4

        let lifecycle = TodoLifecyclePayload(
            todoId: "todo-lifecycle",
            actorMemberId: actorMemberId,
            expectedUpdatedAt: expectedUpdatedAt
        )

        return [
            .guideCreate(makeGuideCreateOperationPayload()),
            .statusTransition(
                TodoStatusTransitionPayload(
                    todoId: "todo-status",
                    from: .pending,
                    to: .done,
                    actorMemberId: actorMemberId,
                    expectedUpdatedAt: expectedUpdatedAt
                )
            ),
            .scheduleShift(
                TodoScheduleShiftPayload(
                    targetTodoId: "todo-shift",
                    offset: offset,
                    affectedTodoIds: ["todo-shift", "todo-related"],
                    actorMemberId: actorMemberId,
                    expectedUpdatedAtByTodoId: [
                        "todo-shift": expectedUpdatedAt,
                        "todo-related": expectedUpdatedAt.addingTimeInterval(1)
                    ]
                )
            ),
            .customTodoCreate(
                TodoCustomTodoCreatePayload(
                    title: "Custom Todo",
                    memberIds: ["child-1"],
                    subjectKind: .member,
                    guideId: nil,
                    windowStart: "2026-05-01",
                    windowEnd: "2026-05-01",
                    precision: .day,
                    dueAt: nil,
                    actorMemberId: actorMemberId
                )
            ),
            .customTodoCreate(
                TodoCustomTodoCreatePayload(
                    title: "Family Todo",
                    memberIds: [],
                    subjectKind: .family,
                    guideId: "guide-custom",
                    windowStart: "2026-05-02",
                    windowEnd: "2026-05-03",
                    precision: .day,
                    dueAt: expectedUpdatedAt,
                    actorMemberId: actorMemberId
                )
            ),
            .softDeleteTodo(lifecycle),
            .archiveTodo(lifecycle),
            .restoreTodo(lifecycle),
            .undoDeleteTodo(lifecycle),
            .permanentlyDeleteTodo(lifecycle),
            .guideUnsubscribe(
                TodoGuideUnsubscribePayload(
                    subscriptionId: "guide-lifecycle__child-1",
                    subjectMemberId: "child-1",
                    guideId: "guide-lifecycle",
                    guideVersion: 1,
                    actorMemberId: actorMemberId
                )
            ),
            .guideUpgrade(
                TodoGuideUpgradePayload(
                    subscriptionId: "guide-lifecycle__child-1",
                    subjectMemberId: "child-1",
                    guideId: "guide-lifecycle",
                    guideVersion: 1,
                    toVersion: 2,
                    actorMemberId: actorMemberId
                )
            )
        ]
    }

    @Test("Guide operation snapshots dual-write IDs and read legacy or transition forms")
    @MainActor func guideOperationSnapshotCompatibility() throws {
        let payload = makeGuideTodoCreate(
            sourceGuideItemId: "item-1",
            title: "Guide Todo",
            sortOrder: 1,
            taskType: nil
        )
        let transition = TodoRepository.guideTodoOperationData(payload)
        #expect(transition["id"] as? String == payload.id)
        #expect(transition["todo_id"] as? String == payload.id)
        #expect(TodoRepository.guideTodoOperationSnapshot(transition)?.id == payload.id)

        var legacy = transition
        legacy.removeValue(forKey: "todo_id")
        #expect(TodoRepository.guideTodoOperationSnapshot(legacy)?.id == payload.id)

        let activity = TodoRepository.guideActivityData(
            todoIDs: [payload.id],
            actorMemberId: "authenticated-member",
            actorName: "Trusted Member"
        )
        #expect(activity["action"] as? String == TodoActivityAction.subscriptionSubscribed.rawValue)
        #expect(activity["created_by"] as? String == "authenticated-member")
        #expect(activity["actor_member_id"] as? String == "authenticated-member")
        #expect(activity["actor_name"] as? String == "Trusted Member")
        var readableActivity = activity
        readableActivity["created_at"] = Timestamp(date: Date(timeIntervalSince1970: 100))
        let decodedActivity = try #require(
            TodoRepository().activityFromData(id: "transition-activity", data: readableActivity)
        )
        #expect(decodedActivity.actorMemberId == "authenticated-member")
        #expect(decodedActivity.actorName == "Trusted Member")
        #expect(decodedActivity.action == .subscriptionSubscribed)
    }
    private func makeGuideCreateOperationPayload() -> TodoGuideCreatePayload {
        let guideId = "guide-operation"
        let subjectMemberId = "child-1"
        let subscriptionId = "\(guideId)__\(subjectMemberId)"

        return TodoGuideCreatePayload(
            guideId: guideId,
            guideVersion: 1,
            subjectMemberId: subjectMemberId,
            anchorDate: Date(timeIntervalSince1970: 1_800_000_000),
            anchorKind: .birthDate,
            subscriptionId: subscriptionId,
            activityId: "\(subscriptionId)__subscribed",
            todoCreates: [
                makeGuideTodoCreate(
                    sourceGuideItemId: "item-1",
                    title: "First Guide Todo",
                    sortOrder: 1,
                    taskType: .preEventCountdown
                ),
                makeGuideTodoCreate(
                    sourceGuideItemId: "item-2",
                    title: "Second Guide Todo",
                    sortOrder: 2,
                    taskType: nil
                )
            ]
        )
    }

    private func makeGuideTodoCreate(
        sourceGuideItemId: String,
        title: String,
        sortOrder: Int,
        taskType: TaskType?
    ) -> TodoGuideTodoCreate {
        let guideId = "guide-operation"
        let subjectMemberId = "child-1"
        let subscriptionId = "\(guideId)__\(subjectMemberId)"

        return TodoGuideTodoCreate(
            id: "\(subscriptionId)__\(sourceGuideItemId)",
            title: title,
            guideId: guideId,
            sourceGuideId: guideId,
            sourceGuideItemId: sourceGuideItemId,
            subscriptionId: subscriptionId,
            guideVersion: 1,
            subjectMemberId: subjectMemberId,
            anchorRef: AnchorRef(ownerMemberId: subjectMemberId, kind: .birthDate),
            scheduleRule: ScheduleRule(distance: DateComponents(day: sortOrder)),
            sortOrder: sortOrder,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            taskType: taskType
        )
    }

    private func invalidCustomCreateRequests() -> [(String, String, TodoCustomTodoRequest, String)] {
        [
            (
                "blank family id",
                " ",
                makeCustomTodoRequest(),
                "Family not loaded. Please try again."
            ),
            (
                "member subject without member",
                "family-1",
                makeCustomTodoRequest(memberIds: []),
                "Choose a member, Family, or Undetermined before saving this Todo."
            ),
            (
                "family subject with member",
                "family-1",
                makeCustomTodoRequest(memberIds: ["child-1"], subjectKind: .family),
                "Family Todos cannot include selected members."
            ),
            (
                "time-bearing start date",
                "family-1",
                makeCustomTodoRequest(windowStart: "2026-05-01T12:00:00Z"),
                "Choose a valid date-only schedule before saving this Todo."
            ),
            (
                "start after end",
                "family-1",
                makeCustomTodoRequest(windowStart: "2026-05-02"),
                "Todo schedule start must be on or before the end date."
            )
        ]
    }

    private func makeCustomTodoRequest(
        memberIds: [String] = ["child-1"],
        subjectKind: SubjectKind = .member,
        windowStart: String = "2026-05-01"
    ) -> TodoCustomTodoRequest {
        TodoCustomTodoRequest(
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

    private func makeChainShiftStorageTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        sortOrder: Int = 1,
        updatedBy: String? = nil,
        shiftIntent: ShiftIntent = .unchanged,
        status: TodoStatus = .pending
    ) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            subscriptionId: "subscription-1",
            title: "Chain Todo \(id)",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "child-1",
            anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
            scheduleRule: ScheduleRule(distance: DateComponents(day: sortOrder)),
            shiftIntent: shiftIntent,
            guideVersion: 1,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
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
            shiftIntent: .pinned(start: "2026-05-01", end: "2026-05-01", precision: .day),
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

}
