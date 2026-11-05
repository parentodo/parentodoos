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
              let createdAt = (data["created_at"] as? Timestamp)?.dateValue() else {
            return nil
        }
        let createdBy = ((data["created_by"] as? String) ?? (data["actor_member_id"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let createdBy, !createdBy.isEmpty else {
            return nil
        }
        let canonicalActor = (data["actor_member_id"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let actorMemberId = canonicalActor?.isEmpty == false
            ? canonicalActor
            : (createdBy == "system" ? nil : createdBy)
        let actorName = activityActorName(from: data)
        let recalculationSummary = activityRecalculationSummary(from: data["summary"])

        return TodoActivity(
            id: id,
            actorMemberId: actorMemberId,
            actorName: actorName,
            action: action,
            targetFamilyId: data["target_family_id"] as? String,
            targetMemberIds: data["target_member_ids"] as? [String] ?? [],
            targetSubscriptionIds: data["target_subscription_ids"] as? [String] ?? [],
            targetTodoIds: targetTodoIds,
            previousStatus: (data["previous_status"] as? String).flatMap { TodoStatus(rawValue: $0) },
            beforeSnapshot: activitySnapshots(from: data["before_snapshot"]),
            afterSnapshot: activitySnapshots(from: data["after_snapshot"]),
            recalculationSummary: recalculationSummary,
            createdAt: createdAt
        )
    }
    nonisolated private func activityActorName(from data: [String: Any]) -> String? {
        guard let value = data["actor_name"] as? String else { return nil }
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    nonisolated private func activityRecalculationSummary(from value: Any?) -> TodoActivityRecalculationSummary? {
        guard let summary = value as? [String: Any] else { return nil }
        return TodoActivityRecalculationSummary(
            targetCount: summary["target_count"] as? Int ?? 0,
            changedCount: summary["changed"] as? Int ?? 0,
            noopCount: summary["noop"] as? Int ?? 0,
            skippedCount: summary["skipped"] as? Int ?? 0
        )
    }

    nonisolated private func activitySnapshots(from value: Any?) -> [TodoSnapshot] {
        guard let rows = value as? [[String: Any]] else { return [] }
        return rows.compactMap(activitySnapshot(from:))
    }

    nonisolated private func activitySnapshot(from data: [String: Any]) -> TodoSnapshot? {
        guard let todoId = (data["todo_id"] as? String) ?? (data["id"] as? String),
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
            completedAt: (data["completed_at"] as? Timestamp)?.dateValue(),
            occurredOn: data["occurred_on"] as? String,
            subjectName: data["subject_name"] as? String,
            completerName: data["completer_name"] as? String
        )
    }

}
