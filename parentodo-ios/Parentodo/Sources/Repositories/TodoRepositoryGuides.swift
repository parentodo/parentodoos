import Foundation
import FirebaseFirestore

private struct GuideSubscriptionRecord {
    let guideRecordId: String
    let subscription: GuideSubscription
}

private struct GuideSubscriptionIdentity {
    let guideId: String
    let subjectKind: SubjectKind
    let guideVersion: Int
}

private struct GuideTodoCreationContext {
    let guideId: String
    let subscriptionId: String
    let memberId: String
    let anchorRef: AnchorRef
    let anchorDate: Date
}

private enum GuideProjectionError: Error {
    case malformedSubscription(documentId: String, field: String)
    case inconsistentGuideGroup(documentId: String)
}

extension TodoRepository {
    func fetchGuides(familyId: String) async throws -> [GuideRecord] {
        let query = db.collection("family").document(familyId).collection("guideSubscriptions")
        let snapshot = try await query.getDocuments()
        let records = try snapshot.documents.map {
            try guideSubscriptionRecordFromDocument(id: $0.documentID, data: $0.data())
        }
        return try Dictionary(grouping: records, by: \.guideRecordId)
            .values
            .map { records in
                try guideRecordFromSubscriptions(
                    guideDocumentId: records[0].guideRecordId,
                    subscriptions: records.map(\.subscription)
                )
            }
            .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }

    private func guideSubscriptionRecordFromDocument(
        id: String,
        data: [String: Any]
    ) throws -> GuideSubscriptionRecord {
        let subscription = try guideSubscriptionFromDocument(id: id, data: data)
        guard let guideRecordId = (data["guide_document_id"] as? String) ?? (data["guide_id"] as? String),
              !guideRecordId.isEmpty else {
            throw GuideProjectionError.malformedSubscription(
                documentId: id,
                field: "guide_document_id|guide_id"
            )
        }
        return GuideSubscriptionRecord(guideRecordId: guideRecordId, subscription: subscription)
    }

    private func guideSubscriptionFromDocument(
        id: String,
        data: [String: Any]
    ) throws -> GuideSubscription {
        let identity = try guideSubscriptionIdentity(id: id, data: data)
        let anchorRef = try guideSubscriptionAnchor(
            id: id,
            data: data,
            subjectKind: identity.subjectKind
        )
        return GuideSubscription(
            id: id,
            guideId: identity.guideId,
            subjectKind: identity.subjectKind,
            subjectMemberId: data["subject_member_id"] as? String,
            anchorRef: anchorRef,
            guideVersion: identity.guideVersion,
            startedAt: try requiredStartedAt(id: id, data: data),
            revisionDate: try optionalDate("updated_at", id: id, data: data),
            unsubscribedAt: try optionalDate("unsubscribed_at", id: id, data: data),
            pendingUpgradeTo: try optionalInt("pending_upgrade_to", id: id, data: data),
            approvedAt: try optionalDate("approved_at", id: id, data: data)
        )
    }

    private func guideSubscriptionIdentity(
        id: String,
        data: [String: Any]
    ) throws -> GuideSubscriptionIdentity {
        guard !id.isEmpty else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "document_id")
        }
        guard let guideId = data["guide_id"] as? String, !guideId.isEmpty else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "guide_id")
        }
        guard let rawKind = data["subject_kind"] as? String,
              let subjectKind = SubjectKind(rawValue: rawKind) else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "subject_kind")
        }
        guard let guideVersion = data["guide_version"] as? Int, guideVersion > 0 else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "guide_version")
        }
        return GuideSubscriptionIdentity(
            guideId: guideId,
            subjectKind: subjectKind,
            guideVersion: guideVersion
        )
    }

    private func guideSubscriptionAnchor(
        id: String,
        data: [String: Any],
        subjectKind: SubjectKind
    ) throws -> AnchorRef {
        guard let value = data["anchor_ref"], let anchorRef = decodeAnchorRef(value) else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "anchor_ref")
        }
        if subjectKind == .member {
            guard let memberId = data["subject_member_id"] as? String,
                  !memberId.isEmpty,
                  memberId == anchorRef.ownerMemberId else {
                throw GuideProjectionError.malformedSubscription(
                    documentId: id,
                    field: "subject_member_id"
                )
            }
        }
        return anchorRef
    }

    private func requiredStartedAt(id: String, data: [String: Any]) throws -> Date {
        guard let timestamp = data["subscribed_at"] as? Timestamp else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "subscribed_at")
        }
        return timestamp.dateValue()
    }

    private func optionalDate(_ field: String, id: String, data: [String: Any]) throws -> Date? {
        guard let value = data[field], !(value is NSNull) else { return nil }
        guard let timestamp = value as? Timestamp else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: field)
        }
        return field == "updated_at" ? TodoMutationTimestampRepository.revisionDate(timestamp) : timestamp.dateValue()
    }

    private func optionalInt(_ field: String, id: String, data: [String: Any]) throws -> Int? {
        guard let value = data[field], !(value is NSNull) else { return nil }
        guard let integer = value as? Int else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: field)
        }
        return integer
    }

    private func guideRecordFromSubscriptions(
        guideDocumentId: String,
        subscriptions: [GuideSubscription]
    ) throws -> GuideRecord {
        guard !guideDocumentId.isEmpty,
              let first = subscriptions.first,
              subscriptions.allSatisfy({ $0.guideId == first.guideId }),
              subscriptions.allSatisfy({ $0.anchorRef?.kind == first.anchorRef?.kind }),
              let anchorKind = first.anchorRef?.kind else {
            throw GuideProjectionError.inconsistentGuideGroup(documentId: guideDocumentId)
        }
        let unsubscribedAt = subscriptions.allSatisfy { $0.unsubscribedAt != nil }
            ? subscriptions.compactMap(\.unsubscribedAt).max()
            : nil
        let updatedAt = subscriptions.compactMap(\.revisionDate).max()
        let pendingUpgradeTargets = Set(subscriptions.compactMap(\.pendingUpgradeTo))
        guard pendingUpgradeTargets.count <= 1 else {
            throw GuideProjectionError.inconsistentGuideGroup(documentId: guideDocumentId)
        }
        return GuideRecord(
            id: guideDocumentId,
            sourceGuideId: first.guideId,
            anchorType: AnchorType(anchorKind: anchorKind),
            guideVersion: subscriptions.map(\.guideVersion).max() ?? first.guideVersion,
            createdAt: subscriptions.map(\.startedAt).min(),
            updatedAt: updatedAt,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: pendingUpgradeTargets.first,
            subscriptions: subscriptions
        )
    }
}

enum GuideCreationError: Error {
    case invalidScheduleRule
}

extension TodoRepository {
    func guideCreatePayload(
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) throws -> TodoGuideCreatePayload {
        let subscriptionId = "\(guide.id)__\(memberId)"
        let anchorRef = AnchorRef(
            ownerMemberId: memberId,
            kind: AnchorKind(anchorType: guide.anchorType)
        )
        let context = GuideTodoCreationContext(
            guideId: guide.id,
            subscriptionId: subscriptionId,
            memberId: memberId,
            anchorRef: anchorRef,
            anchorDate: anchorDate
        )
        let todoCreates = try guide.items.map { try guideTodoCreate(item: $0, context: context) }
        return TodoGuideCreatePayload(
            guideId: guide.id,
            guideVersion: 1,
            subjectMemberId: memberId,
            anchorDate: anchorDate,
            anchorKind: anchorRef.kind,
            subscriptionId: subscriptionId,
            activityId: "\(subscriptionId)__subscribed",
            todoCreates: todoCreates
        )
    }

    private func guideTodoCreate(
        item: GuideItem,
        context: GuideTodoCreationContext
    ) throws -> TodoGuideTodoCreate {
        let window = ScheduleResolver.resolve(anchor: context.anchorDate, rule: item.scheduleRule)
        let todoCreate = TodoGuideTodoCreate(
            id: "\(context.subscriptionId)__\(item.id)",
            title: item.title,
            guideId: context.guideId,
            sourceGuideId: context.guideId,
            sourceGuideItemId: item.id,
            subscriptionId: context.subscriptionId,
            guideVersion: 1,
            subjectMemberId: context.memberId,
            anchorRef: context.anchorRef,
            scheduleRule: item.scheduleRule,
            sortOrder: item.sortOrder,
            windowStart: window.windowStart,
            windowEnd: window.windowEnd,
            precision: window.precision,
            taskType: item.taskType
        )
        guard todoCreate.isValid else { throw GuideCreationError.invalidScheduleRule }
        return todoCreate
    }

    nonisolated static func guideOperationPayloadData(_ payload: TodoGuideCreatePayload) -> [String: Any] {
        [
            "guide_id": payload.guideId,
            "guide_version": payload.guideVersion,
            "subject_member_id": payload.subjectMemberId,
            "anchor_date": Timestamp(date: payload.anchorDate),
            "anchor_kind": payload.anchorKind.rawValue,
            "subscription_id": payload.subscriptionId,
            "activity_id": payload.activityId,
            "todo_creates": payload.todoCreates.map(guideTodoOperationData)
        ]
    }

    nonisolated static func guideCreatePayload(
        fromOperationData data: [String: Any]
    ) -> TodoGuideCreatePayload? {
        guard let guideId = data["guide_id"] as? String,
              let guideVersion = data["guide_version"] as? Int,
              let subjectMemberId = data["subject_member_id"] as? String,
              let anchorDate = (data["anchor_date"] as? Timestamp)?.dateValue(),
              let anchorKindRaw = data["anchor_kind"] as? String,
              let anchorKind = AnchorKind(rawValue: anchorKindRaw),
              let subscriptionId = data["subscription_id"] as? String,
              let activityId = data["activity_id"] as? String,
              let todoData = data["todo_creates"] as? [[String: Any]] else {
            return nil
        }
        let todoCreates = todoData.compactMap(guideTodoOperationSnapshot)
        guard todoCreates.count == todoData.count else { return nil }
        let payload = TodoGuideCreatePayload(
            guideId: guideId,
            guideVersion: guideVersion,
            subjectMemberId: subjectMemberId,
            anchorDate: anchorDate,
            anchorKind: anchorKind,
            subscriptionId: subscriptionId,
            activityId: activityId,
            todoCreates: todoCreates
        )
        return payload.isValid ? payload : nil
    }
}
