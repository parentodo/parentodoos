import Foundation
import FirebaseFirestore

struct ActiveGuideGeneration: Equatable, Sendable {
    let operationId: String
    let version: Int
}

private struct TodoProjectionContext {
    let activeGenerationBySubscription: [String: ActiveGuideGeneration]
    let inactiveSubscriptionIds: Set<String>
}

extension TodoRepository {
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
        Self.encodeShiftIntentForTransaction(intent)
    }

    nonisolated func decodeShiftIntent(_ value: Any?) -> ShiftIntent? {
        Self.decodeShiftIntentForTransaction(value)
    }

    nonisolated func isPinnedShiftIntent(_ value: Any?) -> Bool {
        Self.isPinnedShiftIntentForTransaction(value)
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

    nonisolated func decodeMember(id: String, data: [String: Any]) -> FamilyMemberInfo? {
        guard let name = data["name"] as? String,
              let role = data["role"] as? String,
              let gender = data["gender"] as? String else { return nil }
        return FamilyMemberInfo(
            id: id,
            name: name,
            role: role,
            gender: gender,
            isBorn: data["is_born"] as? Bool ?? true,
            birthDate: MemberBirthDate.localDate(
                civilDate: data["birth_civil_date"] as? String,
                timestamp: (data["birth_date"] as? Timestamp)?.dateValue()
            ),
            birthCivilDate: data["birth_civil_date"] as? String,
            anchors: decodeMemberAnchors(data["anchors"]),
            archivedAt: (data["archived_at"] as? Timestamp)?.dateValue(),
            archivedBy: data["archived_by"] as? String,
            deletedAt: (data["deleted_at"] as? Timestamp)?.dateValue(),
            scheduledHardDeleteAt: (data["scheduled_hard_delete_at"] as? Timestamp)?.dateValue(),
            userId: data["user_id"] as? String,
            revision: data["revision"] as? Int ?? 0
        )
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
        Self.todoFromTransactionData(id: id, data: data)
    }

    nonisolated func projectedTodos(
        documents: [(id: String, data: [String: Any])],
        activeGenerationBySubscription: [String: ActiveGuideGeneration],
        inactiveSubscriptionIds: Set<String> = []
    ) -> [Todo] {
        let context = TodoProjectionContext(
            activeGenerationBySubscription: activeGenerationBySubscription,
            inactiveSubscriptionIds: inactiveSubscriptionIds
        )
        return documents.compactMap {
            projectedTodo(id: $0.id, data: $0.data, context: context)
        }
        .sorted {
            $0.windowStart == $1.windowStart ? $0.id < $1.id : $0.windowStart < $1.windowStart
        }
    }

    nonisolated private func projectedTodo(
        id: String,
        data: [String: Any],
        context: TodoProjectionContext
    ) -> Todo? {
        guard let subscription = data["subscription_id"] as? String else {
            return todoFromData(id: id, data: data)
        }
        return projectedSubscribedTodo(
            id: id,
            data: data,
            subscription: subscription,
            context: context
        )
    }

    nonisolated private func projectedSubscribedTodo(
        id: String,
        data: [String: Any],
        subscription: String,
        context: TodoProjectionContext
    ) -> Todo? {
        guard !context.inactiveSubscriptionIds.contains(subscription) else { return nil }
        let pending = data["pending_generation"] as? [String: Any]
        let pendingOperation = pending?["operation_id"] as? String
        let payload = pending?["payload"] as? [String: Any]
        guard let generation = context.activeGenerationBySubscription[subscription] else {
            return pending == nil ? todoFromData(id: id, data: data) : nil
        }
        if pendingOperation == generation.operationId {
            return projectedActiveOperationTodo(id: id, data: data, pending: pending, payload: payload)
        }
        return projectedCommittedTodo(id: id, data: data, generation: generation)
    }

    nonisolated private func projectedActiveOperationTodo(
        id: String,
        data: [String: Any],
        pending: [String: Any]?,
        payload: [String: Any]?
    ) -> Todo? {
        guard pending?["removed"] as? Bool != true,
              pending?["deleted"] as? Bool != true,
              hasTodoProjectionFields(payload ?? [:]) else { return nil }
        var mergedData = data
        if let payload {
            mergedData.merge(payload) { _, candidate in candidate }
        }
        return todoFromData(id: id, data: mergedData)
    }

    nonisolated private func projectedCommittedTodo(
        id: String,
        data: [String: Any],
        generation: ActiveGuideGeneration
    ) -> Todo? {
        guard hasTodoProjectionFields(data) else { return nil }
        // generation_operation_id names the last upgrade that wrote the Todo, so an older stamp is normal (#104).
        // Only a Todo an unflipped finalize already wrote carries another stamp and a newer version.
        if let stamp = data["generation_operation_id"] as? String,
           stamp != generation.operationId,
           let version = data["guide_version"] as? Int,
           version > generation.version {
            return nil
        }
        return todoFromData(id: id, data: data)
    }

    nonisolated private func hasTodoProjectionFields(_ data: [String: Any]) -> Bool {
        data["window_start"] is String &&
        data["window_end"] is String &&
        data["precision"] is String &&
        data["status"] is String
    }
}
