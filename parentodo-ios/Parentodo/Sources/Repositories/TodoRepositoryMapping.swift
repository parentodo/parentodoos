import Foundation
import FirebaseFirestore

private struct CanonicalTodoFields {
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let status: TodoStatus
    let title: String

    init?(data: [String: Any]) {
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
              !data.keys.contains("sort_order") || data["sort_order"] is Int else {
            return nil
        }
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.precision = precision
        self.status = status
        self.title = title
    }
}

// MARK: - Firestore Mapping Helpers

extension TodoRepository {
    nonisolated static func todoFromTransactionData(id: String, data: [String: Any]) -> Todo? {
        todoFromCanonicalData(id: id, data: data)
    }

    /// Canonical decoder shared by transaction and snapshot paths.
    nonisolated private static func todoFromCanonicalData(id: String, data: [String: Any]) -> Todo? {
        guard let fields = CanonicalTodoFields(data: data),
              optionalFieldsAreCanonical(data) else {
            CrashLogger.debugLog("[TodoRepository] malformed Todo document id=\(id)")
            return nil
        }
        return todoFromCanonicalFields(id: id, data: data, fields: fields)
    }

    nonisolated private static func todoFromCanonicalFields(
        id: String,
        data: [String: Any],
        fields: CanonicalTodoFields
    ) -> Todo {
        Todo(
            id: id,
            guideId: data["guide_id"] as? String,
            sourceGuideId: data["source_guide_id"] as? String,
            sourceGuideItemId: data["source_guide_item_id"] as? String,
            subscriptionId: data["subscription_id"] as? String,
            title: fields.title,
            subjectKindOverride: (data["subject_kind"] as? String)
                .flatMap { SubjectKind(rawValue: $0) },
            subjectMemberIdOverride: data["subject_member_id"] as? String,
            anchorRef: decodeAnchorRefForTransaction(data["anchor_ref"]),
            anchorOffset: decodeDateComponentsForTransaction(data["anchor_offset"]),
            scheduleRule: decodeScheduleRuleForTransaction(data["schedule_rule"]),
            shiftIntent: decodeShiftIntentForTransaction(data["shift_intent"]),
            guideVersion: data["guide_version"] as? Int,
            sortOrder: data["sort_order"] as? Int ?? .max,
            windowStart: fields.windowStart,
            windowEnd: fields.windowEnd,
            precision: fields.precision,
            dueAt: (data["due_at"] as? Timestamp)?.dateValue(),
            memo: data["memo"] as? String,
            status: fields.status,
            updatedAt: (data["updated_at"] as? Timestamp).map(TodoMutationTimestampRepository.revisionDate),
            updatedBy: data["updated_by"] as? String,
            completedBy: data["completed_by"] as? String,
            completedAt: (data["completed_at"] as? Timestamp)?.dateValue(),
            occurredOn: data["occurred_on"] as? String,
            taskType: (data["task_type"] as? String).flatMap { TaskType(rawValue: $0) },
            createdAt: (data["created_at"] as? Timestamp)?.dateValue(),
            archivedAt: (data["archived_at"] as? Timestamp)?.dateValue(),
            archivedBy: data["archived_by"] as? String,
            deletedAt: (data["deleted_at"] as? Timestamp)?.dateValue(),
            pendingPurgeAt: (data["pending_purge_at"] as? Timestamp)?.dateValue(),
            previousStatus: (data["previous_status"] as? String)
                .flatMap { TodoStatus(rawValue: $0) }
        )
    }

    nonisolated private static func optionalFieldsAreCanonical(_ data: [String: Any]) -> Bool {
        optionalStringFieldsAreCanonical(data) &&
        optionalTimestampFieldsAreCanonical(data) &&
        optionalEnumFieldsAreCanonical(data) &&
        optionalDecodedFieldsAreCanonical(data) &&
        optionalOccurredOnIsCanonical(data)
    }

    nonisolated private static func optionalOccurredOnIsCanonical(_ data: [String: Any]) -> Bool {
        guard let value = nonNullValue("occurred_on", in: data) else { return true }
        guard let occurredOn = value as? String else { return false }
        return CivilDatePolicy.isCanonical(occurredOn)
    }

    nonisolated private static func optionalStringFieldsAreCanonical(_ data: [String: Any]) -> Bool {
        [
            "guide_id", "source_guide_item_id", "subscription_id", "subject_member_id",
            "memo", "updated_by", "completed_by", "archived_by"
        ].allSatisfy { optionalValue($0, in: data, is: String.self) } &&
        optionalOccurredOnIsCanonical(data)
    }

    nonisolated private static func optionalTimestampFieldsAreCanonical(_ data: [String: Any]) -> Bool {
        [
            "due_at", "updated_at", "completed_at", "created_at", "archived_at",
            "deleted_at", "pending_purge_at"
        ].allSatisfy { optionalValue($0, in: data, is: Timestamp.self) }
    }

    nonisolated private static func optionalEnumFieldsAreCanonical(_ data: [String: Any]) -> Bool {
        optionalValue("guide_version", in: data, is: Int.self) &&
        optionalEnumValue("subject_kind", in: data, as: SubjectKind.self) &&
        optionalEnumValue("task_type", in: data, as: TaskType.self) &&
        optionalEnumValue("previous_status", in: data, as: TodoStatus.self)
    }

    nonisolated private static func optionalEnumValue<T: RawRepresentable>(
        _ key: String,
        in data: [String: Any],
        as type: T.Type
    ) -> Bool where T.RawValue == String {
        guard let raw = nonNullValue(key, in: data) else { return true }
        guard let value = raw as? String else { return false }
        return T(rawValue: value) != nil
    }

    nonisolated private static func optionalDecodedFieldsAreCanonical(_ data: [String: Any]) -> Bool {
        let decodedFields: [(String, (Any?) -> Any?)] = [
            ("anchor_ref", { decodeAnchorRefForTransaction($0) }),
            ("anchor_offset", { decodeDateComponentsForTransaction($0) }),
            ("schedule_rule", { decodeScheduleRuleForTransaction($0) }),
            ("shift_intent", { decodeShiftIntentForTransaction($0) })
        ]
        return decodedFields.allSatisfy { key, decode in
            guard let value = nonNullValue(key, in: data) else { return true }
            // lifecycle-shift wrote {} for a pinned intent; an empty offset means none.
            if key == "anchor_offset", (value as? [String: Any])?.isEmpty == true { return true }
            return decode(value) != nil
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
}

extension TodoRepository {
    nonisolated static func encodeShiftIntentForTransaction(_ intent: ShiftIntent) -> [String: Any] {
        switch intent {
        case .unchanged:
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
            return ShiftIntent.unchanged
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
              CivilDatePolicy.parse(start) != nil,
              CivilDatePolicy.parse(end) != nil,
              start <= end,
              let rawPrecision = data["precision"] as? String,
              let precision = Precision(rawValue: rawPrecision) else { return nil }
        return .pinned(start: start, end: end, precision: precision)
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

    nonisolated private static func encodeDateComponentsForTransaction(
        _ components: DateComponents
    ) -> [String: Any] {
        var data: [String: Any] = [:]
        if let year = components.year { data["year"] = year }
        if let month = components.month { data["month"] = month }
        if let weekOfYear = components.weekOfYear { data["week_of_year"] = weekOfYear }
        if let day = components.day { data["day"] = day }
        return data
    }

    nonisolated private static func decodeDateComponentsForTransaction(
        _ value: Any?
    ) -> DateComponents? {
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
        guard let dictionary = value as? [String: Any],
              JSONSerialization.isValidJSONObject(dictionary),
              let data = try? JSONSerialization.data(withJSONObject: dictionary) else {
            return nil
        }
        return try? JSONDecoder().decode(ScheduleRule.self, from: data)
    }
}
