import Foundation
import FirebaseFirestore

// MARK: - GuideSubscription-backed guide records

private typealias GuideSubscriptionRecord = (guideRecordId: String, subscription: GuideSubscription)

private enum GuideProjectionError: Error {
    case malformedSubscription(documentId: String, field: String)
    case inconsistentGuideGroup(documentId: String)
}

extension TodoRepository {

    func fetchGuides(familyId: String) async throws -> [GuideRecord] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("guideSubscriptions")
            .getDocuments()

        // A malformed subscription is schema corruption, not an absent optional row.
        let rows = try snapshot.documents.map { doc in
            try guideSubscriptionRecordFromDocument(id: doc.documentID, data: doc.data())
        }

        return try Dictionary(grouping: rows, by: { $0.guideRecordId })
            .values
            .map { rows in
                try guideRecordFromSubscriptions(
                    guideDocumentId: rows[0].guideRecordId,
                    subscriptions: rows.map(\.subscription)
                )
            }
            .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }

    private func guideSubscriptionRecordFromDocument(
        id: String,
        data: [String: Any]
    ) throws -> GuideSubscriptionRecord {
        let subscription = try guideSubscriptionFromDocument(id: id, data: data)
        guard let guideRecordId = data["guide_document_id"] as? String, !guideRecordId.isEmpty else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "guide_document_id")
        }
        return (guideRecordId, subscription)
    }

    private func guideSubscriptionFromDocument(id: String, data: [String: Any]) throws -> GuideSubscription {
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
    ) throws -> (guideId: String, subjectKind: SubjectKind, guideVersion: Int) {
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
        return (guideId, subjectKind, guideVersion)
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
                throw GuideProjectionError.malformedSubscription(documentId: id, field: "subject_member_id")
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
        return timestamp.dateValue()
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
        guard !guideDocumentId.isEmpty, let first = subscriptions.first,
              subscriptions.allSatisfy({ $0.guideId == first.guideId }),
              subscriptions.allSatisfy({ $0.anchorRef?.kind == first.anchorRef?.kind }) else {
            throw GuideProjectionError.inconsistentGuideGroup(documentId: guideDocumentId)
        }
        guard let anchorKind = first.anchorRef?.kind else {
            throw GuideProjectionError.inconsistentGuideGroup(documentId: guideDocumentId)
        }
        let unsubscribedAt = subscriptions.allSatisfy { $0.unsubscribedAt != nil }
            ? subscriptions.reduce(into: [Date]()) { dates, subscription in
                if let date = subscription.unsubscribedAt { dates.append(date) }
            }.max()
            : nil
        let updatedAt = subscriptions.reduce(into: [Date]()) { dates, subscription in
            if let date = subscription.revisionDate { dates.append(date) }
        }.max()
        let pendingUpgradeTargets = Set(subscriptions.compactMap(\.pendingUpgradeTo))
        guard pendingUpgradeTargets.count <= 1 else {
            throw GuideProjectionError.inconsistentGuideGroup(documentId: guideDocumentId)
        }
        let pendingUpgradeTo = pendingUpgradeTargets.first
        return GuideRecord(
            id: guideDocumentId,
            sourceGuideId: first.guideId,
            anchorType: AnchorType(anchorKind: anchorKind),
            guideVersion: subscriptions.map(\.guideVersion).max() ?? first.guideVersion,
            createdAt: subscriptions.map(\.startedAt).min(),
            updatedAt: updatedAt,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: pendingUpgradeTo,
            subscriptions: subscriptions
        )
    }
}
enum GuideCreationError: Error {
    case invalidScheduleRule
}

extension TodoRepository {
    func guideTodoPayloads(
        guide: Guide,
        memberId: String,
        actorMemberId: String,
        anchorDate: Date,
        subscriptionId: String,
        anchorRef: [String: Any]
    ) throws -> [[String: Any]] {
        try guide.items.map { item in
            guard let scheduleRule = Self.encodeScheduleRuleForGuideCreation(item.scheduleRule) else {
                throw GuideCreationError.invalidScheduleRule
            }
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            return [
                "title": item.title,
                "guide_id": guide.id,
                "source_guide_id": guide.id,
                "source_guide_item_id": item.id,
                "subscription_id": subscriptionId,
                "guide_version": 1,
                "subject_kind": SubjectKind.member.rawValue,
                "subject_member_id": memberId,
                "anchor_ref": anchorRef,
                "anchor_offset": NSNull(),
                "schedule_rule": scheduleRule,
                "shift_intent": ["kind": "none"],
                "sort_order": item.sortOrder,
                "window_start": window.windowStart,
                "window_end": window.windowEnd,
                "precision": window.precision.rawValue,
                "status": TodoStatus.pending.rawValue,
                "memo": NSNull(),
                "completed_at": NSNull(),
                "completed_by": NSNull(),
                "archived_at": NSNull(),
                "archived_by": NSNull(),
                "deleted_at": NSNull(),
                "pending_purge_at": NSNull(),
                "previous_status": NSNull(),
                "task_type": item.taskType?.rawValue as Any? ?? NSNull(),
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp(),
                "updated_by": actorMemberId
            ]
        }
    }

    nonisolated static func makeGuideCreationTransactionBlock(
        subscriptionRef: DocumentReference,
        todoRefs: [DocumentReference],
        activityRef: DocumentReference,
        guide: Guide,
        memberId: String,
        anchorRef: [String: Any],
        payloads: [[String: Any]],
        actorMemberId: String
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer in
            do {
                let subscription = try transaction.getDocument(subscriptionRef)
                let existingTodos = try todoRefs.map { try transaction.getDocument($0) }
                let activity = try transaction.getDocument(activityRef)
                let guideVersion = subscription.data()?["guide_version"] as? Int ?? 1
                GuideCreationTransactionSupport.applyGuideSubscription(
                    transaction: transaction,
                    reference: subscriptionRef,
                    exists: subscription.exists,
                    guide: guide,
                    memberId: memberId,
                    anchorRef: anchorRef,
                    guideVersion: guideVersion
                )
                GuideCreationTransactionSupport.writeMissingGuideTodos(
                    transaction: transaction,
                    references: todoRefs,
                    existing: existingTodos,
                    payloads: payloads,
                    guideVersion: guideVersion
                )
                GuideCreationTransactionSupport.writeGuideActivity(
                    transaction: transaction,
                    reference: activityRef,
                    exists: activity.exists,
                    todoRefs: todoRefs,
                    actorMemberId: actorMemberId
                )
                return nil
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }


}
private enum GuideCreationTransactionSupport {
    static func applyGuideSubscription(
        transaction: Transaction,
        reference: DocumentReference,
        exists: Bool,
        guide: Guide,
        memberId: String,
        anchorRef: [String: Any],
        guideVersion: Int
    ) {
        if exists {
            transaction.updateData([
                "unsubscribed_at": NSNull(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: reference)
        } else {
            transaction.setData([
                "guide_id": guide.id,
                "guide_document_id": guide.id,
                "subject_kind": SubjectKind.member.rawValue,
                "subject_member_id": memberId,
                "anchor_ref": anchorRef,
                "guide_version": guideVersion,
                "subscribed_at": FieldValue.serverTimestamp(),
                "unsubscribed_at": NSNull(),
                "pending_upgrade_to": NSNull(),
                "approved_at": NSNull(),
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: reference)
        }
    }

    static func writeMissingGuideTodos(
        transaction: Transaction,
        references: [DocumentReference],
        existing: [DocumentSnapshot],
        payloads: [[String: Any]],
        guideVersion: Int
    ) {
        for (index, reference) in references.enumerated() where !existing[index].exists {
            var payload = payloads[index]
            payload["guide_version"] = guideVersion
            transaction.setData(payload, forDocument: reference)
        }
    }

    static func writeGuideActivity(
        transaction: Transaction,
        reference: DocumentReference,
        exists: Bool,
        todoRefs: [DocumentReference],
        actorMemberId: String
    ) {
        guard !exists else { return }
        transaction.setData([
            "action": TodoActivityAction.subscriptionSubscribed.rawValue,
            "created_by": actorMemberId,
            "target_todo_ids": todoRefs.map(\.documentID),
            "before_snapshot": [],
            "after_snapshot": [],
            "previous_status": NSNull(),
            "created_at": FieldValue.serverTimestamp()
        ], forDocument: reference)
    }
}

extension TodoRepository {
    nonisolated static func encodeScheduleRuleForGuideCreation(_ rule: ScheduleRule) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(rule),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return dict
    }
}
