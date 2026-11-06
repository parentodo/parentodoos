import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository storage contract")
struct TodoRepositoryStorageContractTests {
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
