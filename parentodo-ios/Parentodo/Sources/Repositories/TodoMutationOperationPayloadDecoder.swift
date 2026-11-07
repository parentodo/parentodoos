import Foundation
@preconcurrency import FirebaseFirestore

enum TodoMutationOperationPayloadDecoder {
    static func payload(
        type: TodoMutationKind,
        data: [String: Any],
        actorMemberId: String
    ) -> TodoMutationPayload? {
        switch type {
        case .guideCreate:
            TodoMutationOperationGuideCodec.decodePayload(from: data).map(TodoMutationPayload.guideCreate)
        case .statusTransition:
            statusTransitionPayload(from: data, actorMemberId: actorMemberId)
        case .scheduleShift:
            scheduleShiftPayload(from: data, actorMemberId: actorMemberId)
        case .customTodoCreate:
            customTodoCreatePayload(from: data, actorMemberId: actorMemberId)
        case .softDeleteTodo:
            lifecyclePayload(from: data, actorMemberId: actorMemberId).map(TodoMutationPayload.softDeleteTodo)
        case .archiveTodo:
            lifecyclePayload(from: data, actorMemberId: actorMemberId).map(TodoMutationPayload.archiveTodo)
        case .restoreTodo:
            lifecyclePayload(from: data, actorMemberId: actorMemberId).map(TodoMutationPayload.restoreTodo)
        case .undoDeleteTodo:
            lifecyclePayload(from: data, actorMemberId: actorMemberId).map(TodoMutationPayload.undoDeleteTodo)
        case .permanentlyDeleteTodo:
            lifecyclePayload(from: data, actorMemberId: actorMemberId).map(TodoMutationPayload.permanentlyDeleteTodo)
        case .guideUnsubscribe:
            guideUnsubscribePayload(from: data, actorMemberId: actorMemberId)
        case .guideUpgrade:
            guideUpgradePayload(from: data, actorMemberId: actorMemberId)
        }
    }

    private static func statusTransitionPayload(
        from data: [String: Any],
        actorMemberId: String
    ) -> TodoMutationPayload? {
        guard let todoId = data["todo_id"] as? String,
              let fromRaw = data["from"] as? String,
              let from = TodoStatus(rawValue: fromRaw),
              let toRaw = data["to"] as? String,
              let to = TodoStatus(rawValue: toRaw),
              data["actor_member_id"] as? String == actorMemberId,
              let expectedUpdatedAt = revision(from: data["expected_updated_at"]),
              let occurredOn = optionalCanonicalCivilDate(from: data["occurred_on"]) else {
            return nil
        }
        return .statusTransition(
            TodoStatusTransitionPayload(
                todoId: todoId,
                from: from,
                to: to,
                actorMemberId: actorMemberId,
                expectedUpdatedAt: expectedUpdatedAt,
                occurredOn: occurredOn
            )
        )
    }

    private static func scheduleShiftPayload(
        from data: [String: Any],
        actorMemberId: String
    ) -> TodoMutationPayload? {
        guard let targetTodoId = data["target_todo_id"] as? String,
              let affectedTodoIds = data["affected_todo_ids"] as? [String],
              let offsetData = data["offset"] as? [String: Any],
              data["actor_member_id"] as? String == actorMemberId,
              let expectedData = data["expected_updated_at_by_todo_id"] as? [String: Any],
              let expectedUpdatedAtByTodoId = timestamps(from: expectedData),
              let mode = TodoShiftMode(rawValue: data["mode"] as? String ?? "chain") else {
            return nil
        }
        var offset = DateComponents()
        offset.year = offsetData["year"] as? Int
        offset.month = offsetData["month"] as? Int
        offset.weekOfYear = offsetData["week_of_year"] as? Int
        offset.day = offsetData["day"] as? Int
        return .scheduleShift(
            TodoScheduleShiftPayload(
                targetTodoId: targetTodoId,
                offset: offset,
                affectedTodoIds: affectedTodoIds,
                actorMemberId: actorMemberId,
                expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId,
                mode: mode
            )
        )
    }

    private static func customTodoCreatePayload(
        from data: [String: Any],
        actorMemberId: String
    ) -> TodoMutationPayload? {
        guard let title = data["title"] as? String,
              let memberIds = data["member_ids"] as? [String],
              let subjectKindRaw = data["subject_kind"] as? String,
              let subjectKind = SubjectKind(rawValue: subjectKindRaw),
              let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw),
              data["actor_member_id"] as? String == actorMemberId,
              let guideId = optionalString(from: data["guide_id"]),
              let dueAt = optionalTimestamp(from: data["due_at"]),
              let selection = optionalSelection(from: data["selection"]),
              let today = optionalString(from: data["today"]),
              let firstWeekday = optionalInt(from: data["first_weekday"]) else {
            return nil
        }
        return .customTodoCreate(
            TodoCustomTodoCreatePayload(
                title: title,
                memberIds: memberIds,
                subjectKind: subjectKind,
                guideId: guideId,
                windowStart: windowStart,
                windowEnd: windowEnd,
                precision: precision,
                dueAt: dueAt,
                actorMemberId: actorMemberId,
                selection: selection,
                today: today,
                firstWeekday: firstWeekday
            )
        )
    }

    private static func lifecyclePayload(
        from data: [String: Any],
        actorMemberId: String
    ) -> TodoLifecyclePayload? {
        guard let todoId = data["todo_id"] as? String,
              data["actor_member_id"] as? String == actorMemberId,
              let expectedUpdatedAt = revision(from: data["expected_updated_at"]) else {
            return nil
        }
        return TodoLifecyclePayload(
            todoId: todoId,
            actorMemberId: actorMemberId,
            expectedUpdatedAt: expectedUpdatedAt
        )
    }

    private static func guideUnsubscribePayload(
        from data: [String: Any],
        actorMemberId: String
    ) -> TodoMutationPayload? {
        guard let subscriptionId = data["subscription_id"] as? String,
              let subjectMemberId = data["subject_member_id"] as? String,
              let guideId = data["guide_id"] as? String,
              let guideVersion = data["guide_version"] as? Int,
              data["actor_member_id"] as? String == actorMemberId else {
            return nil
        }
        return .guideUnsubscribe(
            TodoGuideUnsubscribePayload(
                subscriptionId: subscriptionId,
                subjectMemberId: subjectMemberId,
                guideId: guideId,
                guideVersion: guideVersion,
                actorMemberId: actorMemberId,
                expectedSubscriptionUpdatedAt: revision(from: data["expected_subscription_updated_at"])
            )
        )
    }

    private static func guideUpgradePayload(
        from data: [String: Any],
        actorMemberId: String
    ) -> TodoMutationPayload? {
        guard let subscriptionId = data["subscription_id"] as? String,
              let subjectMemberId = data["subject_member_id"] as? String,
              let guideId = data["guide_id"] as? String,
              let guideVersion = data["guide_version"] as? Int,
              let toVersion = data["to_version"] as? Int,
              data["actor_member_id"] as? String == actorMemberId else {
            return nil
        }
        return .guideUpgrade(
            TodoGuideUpgradePayload(
                subscriptionId: subscriptionId,
                subjectMemberId: subjectMemberId,
                guideId: guideId,
                guideVersion: guideVersion,
                toVersion: toVersion,
                actorMemberId: actorMemberId,
                expectedSubscriptionUpdatedAt: revision(from: data["expected_subscription_updated_at"])
            )
        )
    }
}

extension TodoMutationOperationPayloadDecoder {
    private static func revision(from value: Any?) -> Date? {
        (value as? Timestamp).map(TodoMutationTimestampRepository.revisionDate)
    }

    private static func timestamps(from values: [String: Any]) -> [String: Date]? {
        var result: [String: Date] = [:]
        for (id, value) in values {
            guard let timestamp = revision(from: value) else { return nil }
            result[id] = timestamp
        }
        return result
    }

    private static func optionalString(from value: Any?) -> String?? {
        guard let value, !(value is NSNull) else { return .some(nil) }
        guard let string = value as? String else { return nil }
        return .some(string)
    }
    private static func optionalCanonicalCivilDate(from value: Any?) -> String?? {
        guard let occurredOn = optionalString(from: value) else { return nil }
        guard occurredOn.map(CivilDatePolicy.isCanonical) ?? true else { return nil }
        return .some(occurredOn)
    }

    private static func optionalTimestamp(from value: Any?) -> Date?? {
        guard let value, !(value is NSNull) else { return .some(nil) }
        guard let date = (value as? Timestamp)?.dateValue() else { return nil }
        return .some(date)
    }

    private static func optionalSelection(from value: Any?) -> TodoDateSelection?? {
        guard let value, !(value is NSNull) else { return .some(nil) }
        guard let values = value as? [String: Any],
              let selection = TodoDateSelection.from(jsonValues: values) else { return nil }
        return .some(selection)
    }

    private static func optionalInt(from value: Any?) -> Int?? {
        guard let value, !(value is NSNull) else { return .some(nil) }
        guard let intValue = value as? Int else { return nil }
        return .some(intValue)
    }
}
