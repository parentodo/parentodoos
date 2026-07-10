import Foundation
import FirebaseFirestore

// MARK: - Firestore Mapping Helpers

extension TodoRepository {
    nonisolated static func todoFromTransactionData(id: String, data: [String: Any]) -> Todo? {
        guard let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw),
              let statusRaw = data["status"] as? String,
              let status = TodoStatus(rawValue: statusRaw) else {
            return nil
        }

        let taskType = (data["task_type"] as? String).flatMap { TaskType(rawValue: $0) }

        return Todo(
            id: id,
            guideId: data["guide_id"] as? String,
            sourceGuideItemId: data["source_guide_item_id"] as? String,
            subscriptionId: data["subscription_id"] as? String,
            title: data["title"] as? String ?? "",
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
            taskType: taskType,
            createdAt: (data["created_at"] as? Timestamp)?.dateValue(),
            archivedAt: (data["archived_at"] as? Timestamp)?.dateValue(),
            archivedBy: data["archived_by"] as? String,
            deletedAt: (data["deleted_at"] as? Timestamp)?.dateValue(),
            pendingPurgeAt: (data["pending_purge_at"] as? Timestamp)?.dateValue(),
            previousStatus: (data["previous_status"] as? String).flatMap { TodoStatus(rawValue: $0) }
        )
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
            return .relativeOffset(decodeDateComponentsForTransaction(data["offset"]) ?? DateComponents())
        case "pinned":
            return decodePinnedShiftIntent(data)
        default:
            return nil
        }
    }
    nonisolated private static func decodePinnedShiftIntent(_ data: [String: Any]) -> ShiftIntent? {
        let canonicalStart = data["start"] as? String
        let canonicalEnd = data["end"] as? String
        let legacyStart = (data["window_start"] as? Timestamp).map { $0.dateValue().isoDateString }
        let legacyEnd = (data["window_end"] as? Timestamp).map { $0.dateValue().isoDateString }
        guard let start = canonicalStart ?? legacyStart,
              let end = canonicalEnd ?? legacyEnd,
              canonicalStart == nil || canonicalStart == legacyStart,
              canonicalEnd == nil || canonicalEnd == legacyEnd,
              civilDateForMapping(start) != nil,
              civilDateForMapping(end) != nil,
              start <= end,
              let rawPrecision = data["precision"] as? String,
              let precision = Precision(rawValue: rawPrecision) else { return nil }
        return .pinned(start: start, end: end, precision: precision)
    }

    nonisolated private static func civilDateForMapping(_ value: String) -> Date? {
        guard value.count == 10,
              value[value.index(value.startIndex, offsetBy: 4)] == "-",
              value[value.index(value.startIndex, offsetBy: 7)] == "-" else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value), date.isoDateString == value else { return nil }
        return date
    }

    nonisolated static func isPinnedShiftIntentForTransaction(_ value: Any?) -> Bool {
        guard let data = value as? [String: Any] else { return false }
        return data["kind"] as? String == "pinned"
    }

    nonisolated private static func decodeAnchorRefForTransaction(_ value: Any?) -> AnchorRef? {
        guard let data = value as? [String: Any],
              let ownerMemberId = (data["owner_member_id"] as? String) ?? (data["member_id"] as? String),
              let kindRaw = data["kind"] as? String,
              let kind = AnchorKind(rawValue: kindRaw) else { return nil }
        if let canonical = data["owner_member_id"] as? String,
           let legacy = data["member_id"] as? String,
           canonical != legacy { return nil }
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
        guard let data = value as? [String: Any] else { return nil }
        var components = DateComponents()
        components.year = data["year"] as? Int
        components.month = data["month"] as? Int
        components.weekOfYear = data["week_of_year"] as? Int
        components.day = data["day"] as? Int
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
              let ownerMemberId = (data["owner_member_id"] as? String) ?? (data["member_id"] as? String),
              let kindRaw = data["kind"] as? String,
              let kind = AnchorKind(rawValue: kindRaw) else { return nil }
        if let canonical = data["owner_member_id"] as? String,
           let legacy = data["member_id"] as? String,
           canonical != legacy { return nil }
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
            return .relativeOffset(decodeDateComponents(data["offset"]) ?? DateComponents())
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
        guard let data = value as? [String: Any] else { return nil }
        var components = DateComponents()
        components.year = data["year"] as? Int
        components.month = data["month"] as? Int
        components.weekOfYear = data["week_of_year"] as? Int
        components.day = data["day"] as? Int
        return components == DateComponents() ? nil : components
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
        guard let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw),
              let statusRaw = data["status"] as? String,
              let status = TodoStatus(rawValue: statusRaw) else {
            let ws = data["window_start"]
            let we = data["window_end"]
            let pr = data["precision"]
            let st = data["status"]
            CrashLogger.log(
                "[TodoRepo] SKIP \(id) ws=\(ws != nil) " +
                    "we=\(we != nil) pr=\(pr ?? "nil") st=\(st ?? "nil")"
            )
            return nil
        }

        // Decode task_type (nil for legacy todos or custom todos → Track 1 safety default)
        let taskType: TaskType?
        if let taskTypeRaw = data["task_type"] as? String {
            taskType = TaskType(rawValue: taskTypeRaw)
        } else {
            taskType = nil
        }

        return Todo(
            id: id,
            guideId: data["guide_id"] as? String,
            sourceGuideItemId: data["source_guide_item_id"] as? String,
            subscriptionId: data["subscription_id"] as? String,
            title: data["title"] as? String ?? "",
            subjectKindOverride: (data["subject_kind"] as? String).flatMap { SubjectKind(rawValue: $0) },
            subjectMemberIdOverride: data["subject_member_id"] as? String,
            anchorRef: decodeAnchorRef(data["anchor_ref"]),
            anchorOffset: decodeDateComponents(data["anchor_offset"]),
            scheduleRule: decodeScheduleRule(data["schedule_rule"]),
            shiftIntent: decodeShiftIntent(data["shift_intent"]),
            guideVersion: data["guide_version"] as? Int,
            // Missing sort_order (pre-migration doc) defaults to Int.max so the todo
            // sorts to the back until the next shift re-assigns 1-based sortOrder.
            // Do NOT default to 0: would displace 1-based sortOrder assignments
            // and violate the sortOrder==windowStart invariant on first load.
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
            taskType: taskType,
            createdAt: (data["created_at"] as? Timestamp)?.dateValue(),
            archivedAt: (data["archived_at"] as? Timestamp)?.dateValue(),
            archivedBy: data["archived_by"] as? String,
            deletedAt: (data["deleted_at"] as? Timestamp)?.dateValue(),
            pendingPurgeAt: (data["pending_purge_at"] as? Timestamp)?.dateValue(),
            previousStatus: (data["previous_status"] as? String).flatMap { TodoStatus(rawValue: $0) }
        )
    }

}
