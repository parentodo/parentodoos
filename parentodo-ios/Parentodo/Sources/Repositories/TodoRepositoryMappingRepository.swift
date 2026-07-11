import Foundation
import FirebaseFirestore

// MARK: - Firestore Mapping Helpers

extension TodoRepository {
    nonisolated static func todoFromTransactionData(id: String, data: [String: Any]) -> Todo? {
        todoFromCanonicalData(id: id, data: data)
    }
    /// Canonical decoder shared by transaction and snapshot paths.
    nonisolated private static func todoFromCanonicalData(id: String, data: [String: Any]) -> Todo? {
        guard let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              CivilDatePolicy.parse(windowStart) != nil,
              CivilDatePolicy.parse(windowEnd) != nil,
              windowStart <= windowEnd,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw),
              let statusRaw = data["status"] as? String,
              let status = TodoStatus(rawValue: statusRaw),
              let title = data["title"] as? String,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (!data.keys.contains("sort_order") || data["sort_order"] is Int),
              optionalFieldsAreCanonical(data) else {
            CrashLogger.debugLog("[TodoRepository] malformed Todo document id=\(id)")
            return nil
        }

        return Todo(
            id: id,
            guideId: data["guide_id"] as? String,
            sourceGuideItemId: data["source_guide_item_id"] as? String,
            subscriptionId: data["subscription_id"] as? String,
            title: title,
            subjectKindOverride: (data["subject_kind"] as? String).flatMap { SubjectKind(rawValue: $0) },
            subjectMemberIdOverride: data["subject_member_id"] as? String,
            anchorRef: decodeAnchorRefForTransaction(data["anchor_ref"]),
            anchorOffset: decodeDateComponentsForTransaction(data["anchor_offset"]),
            scheduleRule: decodeScheduleRuleForTransaction(data["schedule_rule"]),
            shiftIntent: decodeShiftIntentForTransaction(data["shift_intent"]),
            guideVersion: data["guide_version"] as? Int,
            sortOrder: data["sort_order"] as? Int ?? .max,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: (data["due_at"] as? Timestamp)?.dateValue(),
            memo: data["memo"] as? String,
            status: status,
            updatedAt: (data["updated_at"] as? Timestamp)?.dateValue(),
            updatedBy: data["updated_by"] as? String,
            completedBy: data["completed_by"] as? String,
            completedAt: (data["completed_at"] as? Timestamp)?.dateValue(),
            taskType: (data["task_type"] as? String).flatMap { TaskType(rawValue: $0) },
            createdAt: (data["created_at"] as? Timestamp)?.dateValue(),
            archivedAt: (data["archived_at"] as? Timestamp)?.dateValue(),
            archivedBy: data["archived_by"] as? String,
            deletedAt: (data["deleted_at"] as? Timestamp)?.dateValue(),
            pendingPurgeAt: (data["pending_purge_at"] as? Timestamp)?.dateValue(),
            previousStatus: (data["previous_status"] as? String).flatMap { TodoStatus(rawValue: $0) }
        )
    }

    nonisolated private static func optionalFieldsAreCanonical(_ data: [String: Any]) -> Bool {
        let stringKeys = [
            "guide_id", "source_guide_item_id", "subscription_id", "subject_member_id",
            "memo", "updated_by", "completed_by", "archived_by"
        ]
        let timestampKeys = [
            "due_at", "updated_at", "completed_at", "created_at", "archived_at",
            "deleted_at", "pending_purge_at"
        ]
        guard stringKeys.allSatisfy({ optionalValue($0, in: data, is: String.self) }),
              timestampKeys.allSatisfy({ optionalValue($0, in: data, is: Timestamp.self) }),
              optionalValue("guide_version", in: data, is: Int.self) else {
            return false
        }
        if let raw = nonNullValue("subject_kind", in: data),
           (!(raw is String) || SubjectKind(rawValue: raw as? String ?? "") == nil) {
            return false
        }
        if let raw = nonNullValue("task_type", in: data),
           (!(raw is String) || TaskType(rawValue: raw as? String ?? "") == nil) {
            return false
        }
        if let raw = nonNullValue("previous_status", in: data),
           (!(raw is String) || TodoStatus(rawValue: raw as? String ?? "") == nil) {
            return false
        }
        let decodedFields: [(String, (Any?) -> Any?)] = [
            ("anchor_ref", { decodeAnchorRefForTransaction($0) }),
            ("anchor_offset", { decodeDateComponentsForTransaction($0) }),
            ("schedule_rule", { decodeScheduleRuleForTransaction($0) }),
            ("shift_intent", { decodeShiftIntentForTransaction($0) })
        ]
        return decodedFields.allSatisfy { key, decode in
            nonNullValue(key, in: data).map { decode($0) != nil } ?? true
        }
    }

    nonisolated private static func nonNullValue(_ key: String, in data: [String: Any]) -> Any? {
        guard let value = data[key], !(value is NSNull) else { return nil }
        return value
    }

    nonisolated private static func optionalValue<T>(
        _ key: String,
        in data: [String: Any],
        is type: T.Type
    ) -> Bool {
        guard let value = data[key], !(value is NSNull) else { return true }
        return value is T
    }
    nonisolated static func encodeShiftIntentForTransaction(_ intent: ShiftIntent) -> [String: Any] {
        switch intent {
        case .none:
            return ["kind": "none"]
        case .relativeOffset(let offset):
            return [
                "kind": "relativeOffset",
                "offset": encodeDateComponentsForTransaction(offset)
            ]
        case .pinned(let start, let end, let precision):
            return [
                "kind": "pinned",
                "start": start,
                "end": end,
                "precision": precision.rawValue
            ]
        }
    }

    nonisolated static func decodeShiftIntentForTransaction(_ value: Any?) -> ShiftIntent? {
        guard let data = value as? [String: Any],
              let kind = data["kind"] as? String else { return nil }
        switch kind {
        case "none":
            return ShiftIntent.none
        case "relativeOffset":
            guard let offset = decodeDateComponentsForTransaction(data["offset"]) else { return nil }
            return .relativeOffset(offset)
        case "pinned":
            return decodePinnedShiftIntent(data)
        default:
            return nil
        }
    }
    nonisolated private static func decodePinnedShiftIntent(_ data: [String: Any]) -> ShiftIntent? {
        guard let start = data["start"] as? String,
              let end = data["end"] as? String,
              data["window_start"] == nil,
              data["window_end"] == nil,
              civilDateForMapping(start) != nil,
              civilDateForMapping(end) != nil,
              start <= end,
              let rawPrecision = data["precision"] as? String,
              let precision = Precision(rawValue: rawPrecision) else { return nil }
        return .pinned(start: start, end: end, precision: precision)
    }

    nonisolated private static func civilDateForMapping(_ value: String) -> Date? {
        CivilDatePolicy.parse(value)
    }

    nonisolated static func isPinnedShiftIntentForTransaction(_ value: Any?) -> Bool {
        guard let data = value as? [String: Any] else { return false }
        return data["kind"] as? String == "pinned"
    }

    nonisolated private static func decodeAnchorRefForTransaction(_ value: Any?) -> AnchorRef? {
        guard let data = value as? [String: Any],
              data["member_id"] == nil,
              let ownerMemberId = data["owner_member_id"] as? String,
              !ownerMemberId.isEmpty,
              let kindRaw = data["kind"] as? String,
              let kind = AnchorKind(rawValue: kindRaw) else { return nil }
        return AnchorRef(ownerMemberId: ownerMemberId, kind: kind)
    }

    nonisolated private static func encodeDateComponentsForTransaction(_ components: DateComponents) -> [String: Any] {
        var data: [String: Any] = [:]
        if let year = components.year { data["year"] = year }
        if let month = components.month { data["month"] = month }
        if let weekOfYear = components.weekOfYear { data["week_of_year"] = weekOfYear }
        if let day = components.day { data["day"] = day }
        return data
    }

    nonisolated private static func decodeDateComponentsForTransaction(_ value: Any?) -> DateComponents? {
        guard let data = value as? [String: Any], !data.isEmpty else { return nil }
        var components = DateComponents()
        for (key, value) in data {
            guard let intValue = value as? Int else { return nil }
            switch key {
            case "year": components.year = intValue
            case "month": components.month = intValue
            case "week_of_year": components.weekOfYear = intValue
            case "day": components.day = intValue
            default: return nil
            }
        }
        return components == DateComponents() ? nil : components
    }

    nonisolated private static func decodeScheduleRuleForTransaction(_ value: Any?) -> ScheduleRule? {
        guard let dict = value as? [String: Any],
              JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict)
        else { return nil }
        return try? JSONDecoder().decode(ScheduleRule.self, from: data)
    }

    nonisolated func encodeAnchorRef(_ ref: AnchorRef) -> [String: Any] {
        [
            "owner_member_id": ref.ownerMemberId,
            "kind": ref.kind.rawValue
        ]
    }

    nonisolated func decodeAnchorRef(_ value: Any?) -> AnchorRef? {
        guard let data = value as? [String: Any],
              data["member_id"] == nil,
              let ownerMemberId = data["owner_member_id"] as? String,
              !ownerMemberId.isEmpty,
              let kindRaw = data["kind"] as? String,
              let kind = AnchorKind(rawValue: kindRaw) else { return nil }
        return AnchorRef(ownerMemberId: ownerMemberId, kind: kind)
    }

    nonisolated func encodeShiftIntent(_ intent: ShiftIntent) -> [String: Any] {
        switch intent {
        case .none:
            return ["kind": "none"]
        case .relativeOffset(let offset):
            return [
                "kind": "relativeOffset",
                "offset": encodeDateComponents(offset)
            ]
        case .pinned(let start, let end, let precision):
            return [
                "kind": "pinned",
                "start": start,
                "end": end,
                "precision": precision.rawValue
            ]
        }
    }

    nonisolated func decodeShiftIntent(_ value: Any?) -> ShiftIntent? {
        guard let data = value as? [String: Any],
              let kind = data["kind"] as? String else { return nil }
        switch kind {
        case "none":
            return ShiftIntent.none
        case "relativeOffset":
            guard let offset = decodeDateComponents(data["offset"]) else {
                return nil
            }
            return .relativeOffset(offset)
        case "pinned":
            return Self.decodePinnedShiftIntent(data)
        default:
            return nil
        }
    }

    nonisolated func isPinnedShiftIntent(_ value: Any?) -> Bool {
        guard let data = value as? [String: Any] else { return false }
        return data["kind"] as? String == "pinned"
    }

    nonisolated func encodeDateComponents(_ components: DateComponents) -> [String: Any] {
        var data: [String: Any] = [:]
        if let year = components.year { data["year"] = year }
        if let month = components.month { data["month"] = month }
        if let weekOfYear = components.weekOfYear { data["week_of_year"] = weekOfYear }
        if let day = components.day { data["day"] = day }
        return data
    }

    nonisolated func decodeDateComponents(_ value: Any?) -> DateComponents? {
        Self.decodeDateComponentsForTransaction(value)
    }

    nonisolated func decodeMemberAnchors(_ value: Any?) -> [MemberAnchor] {
        guard let rows = value as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let memberId = row["member_id"] as? String,
                  let kindRaw = row["kind"] as? String,
                  let kind = AnchorKind(rawValue: kindRaw),
                  let date = (row["date"] as? Timestamp)?.dateValue() else { return nil }
            return MemberAnchor(memberId: memberId, kind: kind, date: date)
        }
    }

    nonisolated func todoFromDocument(_ doc: QueryDocumentSnapshot) -> Todo? {
        todoFromData(id: doc.documentID, data: doc.data())
    }

    nonisolated func todoFromData(id: String, data: [String: Any]) -> Todo? {
        Self.todoFromCanonicalData(id: id, data: data)
    }

    nonisolated func projectedTodos(
        documents: [(id: String, data: [String: Any])],
        activeOperationBySubscription: [String: String],
        inactiveSubscriptionIds: Set<String> = []
    ) -> [Todo] {
        documents.compactMap { row in
            var data = row.data
            guard let subscription = data["subscription_id"] as? String else {
                return todoFromData(id: row.id, data: data)
            }
            if inactiveSubscriptionIds.contains(subscription) {
                return nil
            }

            let pending = data["pending_generation"] as? [String: Any]
            let pendingOperation = pending?["operation_id"] as? String
            let payload = pending?["payload"] as? [String: Any]
            guard let operation = activeOperationBySubscription[subscription] else {
                return pending == nil ? todoFromData(id: row.id, data: data) : nil
            }
            if pendingOperation == operation {
                if pending?["removed"] as? Bool == true ||
                    pending?["deleted"] as? Bool == true ||
                    !hasTodoProjectionFields(payload ?? [:]) {
                    return nil
                }
                if let payload { data.merge(payload) { _, candidate in candidate } }
            } else if !hasTodoProjectionFields(data) {
                return nil
            } else if let generation = data["generation_operation_id"] as? String,
                      generation != operation {
                return nil
            }
            return todoFromData(id: row.id, data: data)
        }
        .sorted {
            $0.windowStart == $1.windowStart ? $0.id < $1.id : $0.windowStart < $1.windowStart
        }
    }

    private nonisolated func hasTodoProjectionFields(_ data: [String: Any]) -> Bool {
        data["window_start"] is String &&
        data["window_end"] is String &&
        data["precision"] is String &&
        data["status"] is String
    }
}
