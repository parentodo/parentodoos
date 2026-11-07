import Foundation
@preconcurrency import FirebaseFirestore

enum TodoMutationOperationPayloadEncoder {
    static func data(from payload: TodoMutationPayload) -> [String: Any] {
        switch payload {
        case .guideCreate(let value):
            TodoMutationOperationGuideCodec.data(from: value)
        case .statusTransition(let value):
            statusTransitionData(value)
        case .scheduleShift(let value):
            scheduleShiftData(value)
        case .customTodoCreate(let value):
            customTodoCreateData(value)
        case .softDeleteTodo(let value), .archiveTodo(let value), .restoreTodo(let value),
                .undoDeleteTodo(let value), .permanentlyDeleteTodo(let value):
            lifecycleData(value)
        case .guideUnsubscribe(let value):
            guideUnsubscribeData(value)
        case .guideUpgrade(let value):
            guideUpgradeData(value)
        }
    }

    private static func statusTransitionData(_ payload: TodoStatusTransitionPayload) -> [String: Any] {
        [
            "todo_id": payload.todoId,
            "from": payload.from.rawValue,
            "to": payload.to.rawValue,
            "actor_member_id": payload.actorMemberId,
            "expected_updated_at": TodoMutationTimestampRepository.timestamp(payload.expectedUpdatedAt),
            "occurred_on": payload.occurredOn as Any? ?? NSNull()
        ]
    }

    private static func scheduleShiftData(_ payload: TodoScheduleShiftPayload) -> [String: Any] {
        [
            "target_todo_id": payload.targetTodoId,
            "affected_todo_ids": payload.affectedTodoIds,
            "offset": scheduleOffsetData(payload.offset),
            "actor_member_id": payload.actorMemberId,
            "mode": payload.mode.rawValue,
            "expected_updated_at_by_todo_id": payload.expectedUpdatedAtByTodoId.mapValues(
                TodoMutationTimestampRepository.timestamp
            )
        ]
    }

    private static func customTodoCreateData(_ payload: TodoCustomTodoCreatePayload) -> [String: Any] {
        [
            "title": payload.title,
            "member_ids": payload.memberIds,
            "subject_kind": payload.subjectKind.rawValue,
            "guide_id": payload.guideId as Any? ?? NSNull(),
            "window_start": payload.windowStart,
            "window_end": payload.windowEnd,
            "precision": payload.precision.rawValue,
            "due_at": payload.dueAt.map(Timestamp.init(date:)) as Any? ?? NSNull(),
            "actor_member_id": payload.actorMemberId,
            "selection": payload.selection?.jsonValues as Any? ?? NSNull(),
            "today": payload.today as Any? ?? NSNull(),
            "first_weekday": payload.firstWeekday as Any? ?? NSNull()
        ]
    }

    private static func lifecycleData(_ payload: TodoLifecyclePayload) -> [String: Any] {
        [
            "todo_id": payload.todoId,
            "actor_member_id": payload.actorMemberId,
            "expected_updated_at": TodoMutationTimestampRepository.timestamp(payload.expectedUpdatedAt)
        ]
    }

    private static func guideUnsubscribeData(_ payload: TodoGuideUnsubscribePayload) -> [String: Any] {
        [
            "subscription_id": payload.subscriptionId,
            "subject_member_id": payload.subjectMemberId,
            "guide_id": payload.guideId,
            "guide_version": payload.guideVersion,
            "actor_member_id": payload.actorMemberId,
            "expected_subscription_updated_at": payload.expectedSubscriptionUpdatedAt ?? NSNull()
        ]
    }

    private static func guideUpgradeData(_ payload: TodoGuideUpgradePayload) -> [String: Any] {
        [
            "subscription_id": payload.subscriptionId,
            "subject_member_id": payload.subjectMemberId,
            "guide_id": payload.guideId,
            "guide_version": payload.guideVersion,
            "to_version": payload.toVersion,
            "actor_member_id": payload.actorMemberId,
            "expected_subscription_updated_at": payload.expectedSubscriptionUpdatedAt ?? NSNull()
        ]
    }

    private static func scheduleOffsetData(_ offset: DateComponents) -> [String: Int] {
        var values: [String: Int] = [:]
        if let year = offset.year { values["year"] = year }
        if let month = offset.month { values["month"] = month }
        if let weekOfYear = offset.weekOfYear { values["week_of_year"] = weekOfYear }
        if let day = offset.day { values["day"] = day }
        return values
    }
}
