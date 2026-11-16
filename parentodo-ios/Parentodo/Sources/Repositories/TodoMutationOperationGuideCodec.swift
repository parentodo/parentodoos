import Foundation
@preconcurrency import FirebaseFirestore

enum TodoMutationOperationGuideCodec {
    static func decodePayload(from data: [String: Any]) -> TodoGuideCreatePayload? {
        guard let guideId = data["guide_id"] as? String,
              let guideVersion = data["guide_version"] as? Int,
              let subjectMemberId = data["subject_member_id"] as? String,
              let anchorDate = timestamp(from: data["anchor_date"]),
              let subscriptionId = data["subscription_id"] as? String,
              let activityId = data["activity_id"] as? String,
              let todoData = data["todo_creates"] as? [[String: Any]] else {
            return nil
        }
        let todoCreates = todoData.compactMap(decodeTodoCreate(from:))
        guard todoCreates.count == todoData.count,
              let anchorKind = todoCreates.first?.anchorRef.kind else {
            return nil
        }
        return TodoGuideCreatePayload(
            guideId: guideId,
            guideVersion: guideVersion,
            subjectMemberId: subjectMemberId,
            anchorDate: anchorDate,
            anchorKind: anchorKind,
            subscriptionId: subscriptionId,
            activityId: activityId,
            todoCreates: todoCreates,
            anchor: GuideAnchor(firestoreData: data["anchor"])
        )
    }

    static func data(from payload: TodoGuideCreatePayload) -> [String: Any] {
        var data: [String: Any] = [
            "guide_id": payload.guideId,
            "guide_version": payload.guideVersion,
            "subject_member_id": payload.subjectMemberId,
            "anchor_date": Timestamp(date: payload.anchorDate),
            "subscription_id": payload.subscriptionId,
            "activity_id": payload.activityId,
            "todo_creates": payload.todoCreates.map(todoCreateData)
        ]
        if let anchor = payload.anchor { data["anchor"] = anchor.firestoreData }
        return data
    }

    private static func decodeTodoCreate(from data: [String: Any]) -> TodoGuideTodoCreate? {
        guard let id = data["id"] as? String,
              let title = data["title"] as? String,
              let guideId = data["guide_id"] as? String,
              let sourceGuideId = data["source_guide_id"] as? String,
              let sourceGuideItemId = data["source_guide_item_id"] as? String,
              let subscriptionId = data["subscription_id"] as? String,
              let guideVersion = data["guide_version"] as? Int,
              let subjectMemberId = data["subject_member_id"] as? String,
              let anchorRef = anchorRef(from: data["anchor_ref"]),
              let scheduleRule = scheduleRule(from: data["schedule_rule"]),
              let sortOrder = data["sort_order"] as? Int,
              let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw),
              let taskType = optionalTaskType(from: data["task_type"]) else {
            return nil
        }
        return TodoGuideTodoCreate(
            id: id,
            title: title,
            guideId: guideId,
            sourceGuideId: sourceGuideId,
            sourceGuideItemId: sourceGuideItemId,
            subscriptionId: subscriptionId,
            guideVersion: guideVersion,
            subjectMemberId: subjectMemberId,
            anchorRef: anchorRef,
            scheduleRule: scheduleRule,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            taskType: taskType
        )
    }

    private static func todoCreateData(_ payload: TodoGuideTodoCreate) -> [String: Any] {
        [
            "id": payload.id,
            "title": payload.title,
            "guide_id": payload.guideId,
            "source_guide_id": payload.sourceGuideId,
            "source_guide_item_id": payload.sourceGuideItemId,
            "subscription_id": payload.subscriptionId,
            "guide_version": payload.guideVersion,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": payload.subjectMemberId,
            "anchor_ref": [
                "owner_member_id": payload.anchorRef.ownerMemberId,
                "kind": payload.anchorRef.kind.rawValue
            ],
            "anchor_offset": NSNull(),
            "schedule_rule": TodoRepository.encodeScheduleRuleForGuideCreation(payload.scheduleRule) as Any,
            "shift_intent": ["kind": "none"],
            "sort_order": payload.sortOrder,
            "window_start": payload.windowStart,
            "window_end": payload.windowEnd,
            "precision": payload.precision.rawValue,
            "status": TodoStatus.pending.rawValue,
            "memo": NSNull(),
            "completed_at": NSNull(),
            "completed_by": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull(),
            "task_type": payload.taskType?.rawValue as Any? ?? NSNull()
        ]
    }

    private static func timestamp(from value: Any?) -> Date? {
        (value as? Timestamp)?.dateValue()
    }

    private static func optionalTaskType(from value: Any?) -> TaskType?? {
        guard let value, !(value is NSNull) else { return .some(nil) }
        guard let rawValue = value as? String,
              let taskType = TaskType(rawValue: rawValue) else {
            return nil
        }
        return .some(taskType)
    }

    private static func anchorRef(from value: Any?) -> AnchorRef? {
        guard let data = value as? [String: Any],
              let ownerMemberId = data["owner_member_id"] as? String,
              let kindRaw = data["kind"] as? String,
              let kind = AnchorKind(rawValue: kindRaw) else {
            return nil
        }
        return AnchorRef(ownerMemberId: ownerMemberId, kind: kind)
    }

    private static func scheduleRule(from value: Any?) -> ScheduleRule? {
        guard let data = value as? [String: Any],
              JSONSerialization.isValidJSONObject(data),
              let json = try? JSONSerialization.data(withJSONObject: data) else {
            return nil
        }
        return try? JSONDecoder().decode(ScheduleRule.self, from: json)
    }
}
