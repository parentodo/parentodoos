import Foundation
import FirebaseFirestore

struct TodoRepositoryPreparedActivityUpdate {
    let ref: DocumentReference
    let before: Todo
    let fields: [String: Any]
    let after: Todo
}

extension TodoRepository {
    nonisolated static func activityDataForTransaction(
        action: TodoActivityAction,
        actorMemberId: String?,
        before: [Todo],
        after: [Todo]
    ) -> [String: Any] {
        var data: [String: Any] = [
            "created_by": actorMemberId.map { $0 as Any } ?? NSNull(),
            "action": action.rawValue,
            "target_todo_ids": activityTargetTodoIdsForTransaction(before: before, after: after),
            "target_member_ids": activityTargetMemberIdsForTransaction(before: before, after: after),
            "target_subscription_ids": activityTargetSubscriptionIdsForTransaction(before: before, after: after),
            "before_snapshot": before.map(activitySnapshotDataForTransaction),
            "after_snapshot": after.map(activitySnapshotDataForTransaction),
            "created_at": FieldValue.serverTimestamp()
        ]
        data["previous_status"] = before.count == 1 ? before[0].status.rawValue : NSNull()
        return data
    }

    nonisolated static func todoByApplyingFirestoreFieldsForTransaction(
        _ fields: [String: Any],
        to todo: Todo
    ) -> Todo {
        var updated = todo
        for (key, value) in fields {
            switch key {
            case "title":
                if let value = value as? String { updated.title = value }
            case "window_start":
                if let value = value as? String { updated.windowStart = value }
            case "window_end":
                if let value = value as? String { updated.windowEnd = value }
            case "sort_order":
                if let value = value as? Int { updated.sortOrder = value }
            case "guide_version":
                if let value = value as? Int { updated.guideVersion = value }
            case "precision":
                if let value = value as? String, let precision = Precision(rawValue: value) {
                    updated.precision = precision
                }
            case "status":
                if let rawValue = value as? String, let status = TodoStatus(rawValue: rawValue) {
                    updated.status = status
                }
            case "shift_intent":
                updated.shiftIntent = decodeShiftIntentForTransaction(value)
            case "updated_by":
                updated.updatedBy = value as? String
            case "completed_by":
                updated.completedBy = value as? String
            case "completed_at":
                if let timestamp = value as? Timestamp {
                    updated.completedAt = timestamp.dateValue()
                } else if value is FieldValue {
                    updated.completedAt = Date()
                } else {
                    updated.completedAt = nil
                }
            case "archived_at":
                updated = updated.replacingLifecycle(
                    archivedAt: dateValueForTransaction(value),
                    archivedBy: updated.archivedBy,
                    deletedAt: updated.deletedAt,
                    pendingPurgeAt: updated.pendingPurgeAt,
                    previousStatus: updated.previousStatus
                )
            case "archived_by":
                updated = updated.replacingLifecycle(
                    archivedAt: updated.archivedAt,
                    archivedBy: value as? String,
                    deletedAt: updated.deletedAt,
                    pendingPurgeAt: updated.pendingPurgeAt,
                    previousStatus: updated.previousStatus
                )
            case "deleted_at":
                updated = updated.replacingLifecycle(
                    archivedAt: updated.archivedAt,
                    archivedBy: updated.archivedBy,
                    deletedAt: dateValueForTransaction(value),
                    pendingPurgeAt: updated.pendingPurgeAt,
                    previousStatus: updated.previousStatus
                )
            case "pending_purge_at":
                updated = updated.replacingLifecycle(
                    archivedAt: updated.archivedAt,
                    archivedBy: updated.archivedBy,
                    deletedAt: updated.deletedAt,
                    pendingPurgeAt: dateValueForTransaction(value),
                    previousStatus: updated.previousStatus
                )
            case "previous_status":
                updated = updated.replacingLifecycle(
                    archivedAt: updated.archivedAt,
                    archivedBy: updated.archivedBy,
                    deletedAt: updated.deletedAt,
                    pendingPurgeAt: updated.pendingPurgeAt,
                    previousStatus: (value as? String).flatMap { TodoStatus(rawValue: $0) }
                )
            default:
                continue
            }
        }
        return updated
    }

    nonisolated static func activityActionForTransaction(
        before: [Todo],
        after: [Todo],
        fields: [[String: Any]]
    ) -> TodoActivityAction {
        if after.contains(where: { $0.status == .done })
            && before.contains(where: { $0.status.isActive }) {
            return .todoDone
        }
        if after.contains(where: { $0.status == .skipped }) {
            return .todoSkipped
        }
        if after.contains(where: { $0.status.isActive })
            && before.contains(where: { $0.status == .done || $0.status == .skipped }) {
            return .todoUndone
        }
        if fields.contains(where: { isPinnedShiftIntentForTransaction($0["shift_intent"]) }) {
            return .todoShifted
        }
        return .todoShifted
    }

    nonisolated private static func activitySnapshotDataForTransaction(for todo: Todo) -> [String: Any] {
        let snapshot = todo.activitySnapshot
        return [
            "todo_id": snapshot.todoId,
            "title": snapshot.title,
            "status": snapshot.status.rawValue,
            "window_start": snapshot.windowStart,
            "window_end": snapshot.windowEnd,
            "precision": snapshot.precision.rawValue,
            "shift_intent": encodeShiftIntentForTransaction(snapshot.shiftIntent),
            "subject_kind": snapshot.subjectKind.rawValue,
            "subject_member_id": snapshot.subjectMemberId.map { $0 as Any } ?? NSNull(),
            "guide_id": snapshot.guideId.map { $0 as Any } ?? NSNull(),
            "guide_version": snapshot.guideVersion.map { $0 as Any } ?? NSNull(),
            "subscription_id": snapshot.subscriptionId.map { $0 as Any } ?? NSNull(),
            "updated_by": snapshot.updatedBy.map { $0 as Any } ?? NSNull(),
            "completed_by": snapshot.completedBy.map { $0 as Any } ?? NSNull(),
            "completed_at": snapshot.completedAt.map { Timestamp(date: $0) as Any } ?? NSNull()
        ]
    }

    nonisolated private static func activityTargetTodoIdsForTransaction(before: [Todo], after: [Todo]) -> [String] {
        let ids = before.map(\.id) + after.map(\.id)
        return Array(Set(ids)).sorted()
    }
    nonisolated private static func activityTargetMemberIdsForTransaction(before: [Todo], after: [Todo]) -> [String] {
        Array(Set((before + after).compactMap(\.subjectMemberId))).sorted()
    }

    nonisolated private static func activityTargetSubscriptionIdsForTransaction(before: [Todo], after: [Todo]) -> [String] {
        Array(Set((before + after).compactMap(\.subscriptionId))).sorted()
    }

    nonisolated private static func dateValueForTransaction(_ value: Any) -> Date? {
        if let timestamp = value as? Timestamp {
            return timestamp.dateValue()
        }
        if let date = value as? Date {
            return date
        }
        if value is FieldValue {
            return Date()
        }
        return nil
    }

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

        return TodoActivity(
            id: id,
            actorMemberId: (data["created_by"] as? String) ?? (data["actor_member_id"] as? String),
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

    nonisolated func activityData(
        action: TodoActivityAction,
        actorMemberId: String?,
        before: [Todo],
        after: [Todo]
    ) -> [String: Any] {
        var data: [String: Any] = [
            "created_by": actorMemberId.map { $0 as Any } ?? NSNull(),
            "action": action.rawValue,
            "target_todo_ids": activityTargetTodoIds(before: before, after: after),
            "target_member_ids": activityTargetMemberIds(before: before, after: after),
            "target_subscription_ids": activityTargetSubscriptionIds(before: before, after: after),
            "before_snapshot": before.map(activitySnapshotData),
            "after_snapshot": after.map(activitySnapshotData),
            "created_at": FieldValue.serverTimestamp()
        ]
        data["previous_status"] = before.count == 1 ? before[0].status.rawValue : NSNull()
        return data
    }

    nonisolated func activitySnapshotData(for todo: Todo) -> [String: Any] {
        let snapshot = todo.activitySnapshot
        return [
            "todo_id": snapshot.todoId,
            "title": snapshot.title,
            "status": snapshot.status.rawValue,
            "window_start": snapshot.windowStart,
            "window_end": snapshot.windowEnd,
            "precision": snapshot.precision.rawValue,
            "shift_intent": encodeShiftIntent(snapshot.shiftIntent),
            "subject_kind": snapshot.subjectKind.rawValue,
            "subject_member_id": snapshot.subjectMemberId.map { $0 as Any } ?? NSNull(),
            "guide_id": snapshot.guideId.map { $0 as Any } ?? NSNull(),
            "guide_version": snapshot.guideVersion.map { $0 as Any } ?? NSNull(),
            "subscription_id": snapshot.subscriptionId.map { $0 as Any } ?? NSNull(),
            "updated_by": snapshot.updatedBy.map { $0 as Any } ?? NSNull(),
            "completed_by": snapshot.completedBy.map { $0 as Any } ?? NSNull(),
            "completed_at": snapshot.completedAt.map { Timestamp(date: $0) as Any } ?? NSNull()
        ]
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

    nonisolated func todoByApplyingFirestoreFields(_ fields: [String: Any], to todo: Todo) -> Todo {
        var updated = todo
        for (key, value) in fields {
            switch key {
            case "window_start":
                if let value = value as? String { updated.windowStart = value }
            case "window_end":
                if let value = value as? String { updated.windowEnd = value }
            case "sort_order":
                if let value = value as? Int { updated.sortOrder = value }
            case "status":
                if let rawValue = value as? String, let status = TodoStatus(rawValue: rawValue) {
                    updated.status = status
                }
            case "shift_intent":
                updated.shiftIntent = decodeShiftIntent(value)
            case "updated_by":
                updated.updatedBy = value as? String
            case "completed_by":
                updated.completedBy = value as? String
            case "completed_at":
                if let timestamp = value as? Timestamp {
                    updated.completedAt = timestamp.dateValue()
                } else if value is FieldValue {
                    updated.completedAt = Date()
                } else {
                    updated.completedAt = nil
                }
            case "archived_at":
                updated = updated.replacingLifecycle(
                    archivedAt: dateValue(value),
                    archivedBy: updated.archivedBy,
                    deletedAt: updated.deletedAt,
                    pendingPurgeAt: updated.pendingPurgeAt,
                    previousStatus: updated.previousStatus
                )
            case "archived_by":
                updated = updated.replacingLifecycle(
                    archivedAt: updated.archivedAt,
                    archivedBy: value as? String,
                    deletedAt: updated.deletedAt,
                    pendingPurgeAt: updated.pendingPurgeAt,
                    previousStatus: updated.previousStatus
                )
            case "deleted_at":
                updated = updated.replacingLifecycle(
                    archivedAt: updated.archivedAt,
                    archivedBy: updated.archivedBy,
                    deletedAt: dateValue(value),
                    pendingPurgeAt: updated.pendingPurgeAt,
                    previousStatus: updated.previousStatus
                )
            case "pending_purge_at":
                updated = updated.replacingLifecycle(
                    archivedAt: updated.archivedAt,
                    archivedBy: updated.archivedBy,
                    deletedAt: updated.deletedAt,
                    pendingPurgeAt: dateValue(value),
                    previousStatus: updated.previousStatus
                )
            case "previous_status":
                updated = updated.replacingLifecycle(
                    archivedAt: updated.archivedAt,
                    archivedBy: updated.archivedBy,
                    deletedAt: updated.deletedAt,
                    pendingPurgeAt: updated.pendingPurgeAt,
                    previousStatus: (value as? String).flatMap { TodoStatus(rawValue: $0) }
                )
            default:
                continue
            }
        }
        return updated
    }

    nonisolated func activityAction(
        before: [Todo],
        after: [Todo],
        fields: [[String: Any]]
    ) -> TodoActivityAction {
        if after.contains(where: { $0.status == .done })
            && before.contains(where: { $0.status.isActive }) {
            return .todoDone
        }
        if after.contains(where: { $0.status == .skipped }) {
            return .todoSkipped
        }
        if after.contains(where: { $0.status.isActive })
            && before.contains(where: { $0.status == .done || $0.status == .skipped }) {
            return .todoUndone
        }
        if fields.contains(where: { isPinnedShiftIntent($0["shift_intent"]) }) {
            return .todoShifted
        }
        return .todoShifted
    }

    nonisolated private func activityTargetTodoIds(before: [Todo], after: [Todo]) -> [String] {
        let ids = before.map(\.id) + after.map(\.id)
        return Array(Set(ids)).sorted()
    }

    nonisolated private func activityTargetMemberIds(before: [Todo], after: [Todo]) -> [String] {
        Array(Set((before + after).compactMap(\.subjectMemberId))).sorted()
    }

    nonisolated private func activityTargetSubscriptionIds(before: [Todo], after: [Todo]) -> [String] {
        Array(Set((before + after).compactMap(\.subscriptionId))).sorted()
    }
    nonisolated private func dateValue(_ value: Any) -> Date? {
        if let timestamp = value as? Timestamp {
            return timestamp.dateValue()
        }
        if let date = value as? Date {
            return date
        }
        if value is FieldValue {
            return Date()
        }
        return nil
    }
}

private extension Todo {
    func replacingLifecycle(
        archivedAt: Date?,
        archivedBy: String?,
        deletedAt: Date?,
        pendingPurgeAt: Date?,
        previousStatus: TodoStatus?
    ) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            subscriptionId: subscriptionId,
            title: title,
            subjectKindOverride: subjectKindOverride,
            subjectMemberIdOverride: subjectMemberIdOverride,
            anchorRef: anchorRef,
            anchorOffset: anchorOffset,
            scheduleRule: scheduleRule,
            shiftIntent: shiftIntent,
            guideVersion: guideVersion,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: dueAt,
            memo: memo,
            status: status,
            updatedBy: updatedBy,
            completedBy: completedBy,
            completedAt: completedAt,
            taskType: taskType,
            createdAt: createdAt,
            archivedAt: archivedAt,
            archivedBy: archivedBy,
            deletedAt: deletedAt,
            pendingPurgeAt: pendingPurgeAt,
            previousStatus: previousStatus
        )
    }
}
