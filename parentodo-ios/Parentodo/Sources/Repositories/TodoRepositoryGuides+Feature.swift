import Foundation
import FirebaseFirestore

extension TodoRepository {
    func createFromGuide(
        familyId: String, guide: Guide, memberId: String, anchorDate: Date, actorMemberId: String
    ) async throws {
        _ = try await queueGuideCreate(
            familyId: familyId, guide: guide, memberId: memberId,
            anchorDate: anchorDate, actorMemberId: actorMemberId
        )
    }
}

private struct GuideTodoOperationFields {
    let id: String
    let title: String
    let guideId: String
    let sourceGuideId: String
    let sourceGuideItemId: String
    let subscriptionId: String
    let guideVersion: Int
    let subjectMemberId: String
    let anchorRef: AnchorRef
    let scheduleRule: ScheduleRule
    let sortOrder: Int
    let windowStart: String
    let windowEnd: String
    let precision: Precision

    init?(data: [String: Any]) {
        guard let id = (data["todo_id"] as? String) ?? (data["id"] as? String),
              let title = data["title"] as? String,
              let guideId = data["guide_id"] as? String,
              let sourceGuideId = data["source_guide_id"] as? String,
              let sourceGuideItemId = data["source_guide_item_id"] as? String,
              let subscriptionId = data["subscription_id"] as? String,
              let guideVersion = data["guide_version"] as? Int,
              let subjectMemberId = data["subject_member_id"] as? String,
              let anchorData = data["anchor_ref"] as? [String: Any],
              let ownerMemberId = anchorData["owner_member_id"] as? String,
              let anchorKindRaw = anchorData["kind"] as? String,
              let anchorKind = AnchorKind(rawValue: anchorKindRaw),
              let scheduleRule = TodoRepository.decodeScheduleRuleForGuideOperation(
                data["schedule_rule"]
              ),
              let sortOrder = data["sort_order"] as? Int,
              let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw) else {
            return nil
        }
        self.id = id
        self.title = title
        self.guideId = guideId
        self.sourceGuideId = sourceGuideId
        self.sourceGuideItemId = sourceGuideItemId
        self.subscriptionId = subscriptionId
        self.guideVersion = guideVersion
        self.subjectMemberId = subjectMemberId
        self.anchorRef = AnchorRef(ownerMemberId: ownerMemberId, kind: anchorKind)
        self.scheduleRule = scheduleRule
        self.sortOrder = sortOrder
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.precision = precision
    }
}

private enum GuideTodoTaskType {
    case absent
    case value(TaskType)

    init?(rawValue: Any?) {
        guard let rawValue, !(rawValue is NSNull) else {
            self = .absent
            return
        }
        guard let value = rawValue as? String,
              let taskType = TaskType(rawValue: value) else {
            return nil
        }
        self = .value(taskType)
    }

    var taskType: TaskType? {
        switch self {
        case .absent:
            return nil
        case .value(let taskType):
            return taskType
        }
    }
}

extension TodoRepository {
    nonisolated static func guideTodoDocumentData(
        _ payload: TodoGuideTodoCreate,
        actorMemberId: String,
        guideVersion: Int
    ) -> [String: Any] {
        [
            "title": payload.title,
            "guide_id": payload.guideId,
            "source_guide_id": payload.sourceGuideId,
            "source_guide_item_id": payload.sourceGuideItemId,
            "subscription_id": payload.subscriptionId,
            "guide_version": guideVersion,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": payload.subjectMemberId,
            "anchor_ref": [
                "owner_member_id": payload.anchorRef.ownerMemberId,
                "kind": payload.anchorRef.kind.rawValue
            ],
            "anchor_offset": NSNull(),
            "schedule_rule": encodeScheduleRuleForGuideCreation(payload.scheduleRule) as Any,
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
            "task_type": payload.taskType?.rawValue as Any? ?? NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            // OQ2 (account deletion, owner 2026-11-25): the parent who added the Guide. The drain runs as that parent.
            "created_by_member_id": actorMemberId,
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId
        ]
    }

    nonisolated static func encodeScheduleRuleForGuideCreation(
        _ rule: ScheduleRule
    ) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(rule),
              let dictionary = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    nonisolated static func guideTodoOperationData(_ payload: TodoGuideTodoCreate) -> [String: Any] {
        [
            "id": payload.id,
            "todo_id": payload.id,
            "title": payload.title,
            "guide_id": payload.guideId,
            "source_guide_id": payload.sourceGuideId,
            "source_guide_item_id": payload.sourceGuideItemId,
            "subscription_id": payload.subscriptionId,
            "guide_version": payload.guideVersion,
            "subject_member_id": payload.subjectMemberId,
            "anchor_ref": [
                "owner_member_id": payload.anchorRef.ownerMemberId,
                "kind": payload.anchorRef.kind.rawValue
            ],
            "schedule_rule": encodeScheduleRuleForGuideCreation(payload.scheduleRule) as Any,
            "sort_order": payload.sortOrder,
            "window_start": payload.windowStart,
            "window_end": payload.windowEnd,
            "precision": payload.precision.rawValue,
            "task_type": payload.taskType?.rawValue as Any? ?? NSNull()
        ]
    }

    nonisolated static func guideTodoOperationSnapshot(
        _ data: [String: Any]
    ) -> TodoGuideTodoCreate? {
        guard let fields = GuideTodoOperationFields(data: data),
              let taskType = GuideTodoTaskType(rawValue: data["task_type"]) else {
            return nil
        }
        return TodoGuideTodoCreate(
            id: fields.id,
            title: fields.title,
            guideId: fields.guideId,
            sourceGuideId: fields.sourceGuideId,
            sourceGuideItemId: fields.sourceGuideItemId,
            subscriptionId: fields.subscriptionId,
            guideVersion: fields.guideVersion,
            subjectMemberId: fields.subjectMemberId,
            anchorRef: fields.anchorRef,
            scheduleRule: fields.scheduleRule,
            sortOrder: fields.sortOrder,
            windowStart: fields.windowStart,
            windowEnd: fields.windowEnd,
            precision: fields.precision,
            taskType: taskType.taskType
        )
    }

    nonisolated static func decodeScheduleRuleForGuideOperation(_ value: Any?) -> ScheduleRule? {
        guard let dictionary = value as? [String: Any],
              JSONSerialization.isValidJSONObject(dictionary),
              let data = try? JSONSerialization.data(withJSONObject: dictionary) else {
            return nil
        }
        return try? JSONDecoder().decode(ScheduleRule.self, from: data)
    }
}
