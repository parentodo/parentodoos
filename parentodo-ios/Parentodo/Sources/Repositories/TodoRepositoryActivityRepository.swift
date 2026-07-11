import Foundation
import FirebaseFirestore

extension TodoRepository {
    nonisolated func activityFromDocument(_ doc: QueryDocumentSnapshot) -> TodoActivity? {
        activityFromData(id: doc.documentID, data: doc.data())
    }

    nonisolated func activityFromData(id: String, data: [String: Any]) -> TodoActivity? {
        guard let actionRaw = data["action"] as? String,
              let action = TodoActivityAction(rawValue: actionRaw),
              let targetTodoIds = data["target_todo_ids"] as? [String],
              let createdAt = (data["created_at"] as? Timestamp)?.dateValue(),
              let actorMemberId = data["created_by"] as? String,
              !actorMemberId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              data["actor_member_id"] == nil else {
            return nil
        }

        return TodoActivity(
            id: id,
            actorMemberId: actorMemberId,
            action: action,
            targetFamilyId: data["target_family_id"] as? String,
            targetMemberIds: data["target_member_ids"] as? [String] ?? [],
            targetSubscriptionIds: data["target_subscription_ids"] as? [String] ?? [],
            targetTodoIds: targetTodoIds,
            previousStatus: (data["previous_status"] as? String).flatMap { TodoStatus(rawValue: $0) },
            beforeSnapshot: activitySnapshots(from: data["before_snapshot"]),
            afterSnapshot: activitySnapshots(from: data["after_snapshot"]),
            createdAt: createdAt
        )
    }


    nonisolated private func activitySnapshots(from value: Any?) -> [TodoSnapshot] {
        guard let rows = value as? [[String: Any]] else { return [] }
        return rows.compactMap(activitySnapshot(from:))
    }

    nonisolated private func activitySnapshot(from data: [String: Any]) -> TodoSnapshot? {
        guard let todoId = data["todo_id"] as? String,
              let title = data["title"] as? String,
              let statusRaw = data["status"] as? String,
              let status = TodoStatus(rawValue: statusRaw),
              let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw),
              let shiftIntent = decodeShiftIntent(data["shift_intent"]),
              let subjectKindRaw = data["subject_kind"] as? String,
              let subjectKind = SubjectKind(rawValue: subjectKindRaw) else {
            return nil
        }

        return TodoSnapshot(
            todoId: todoId,
            title: title,
            status: status,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            shiftIntent: shiftIntent,
            subjectKind: subjectKind,
            subjectMemberId: data["subject_member_id"] as? String,
            guideId: data["guide_id"] as? String,
            guideVersion: data["guide_version"] as? Int,
            subscriptionId: data["subscription_id"] as? String,
            updatedBy: data["updated_by"] as? String,
            completedBy: data["completed_by"] as? String,
            completedAt: (data["completed_at"] as? Timestamp)?.dateValue()
        )
    }

}
