import Foundation
import FirebaseFirestore

// MARK: - GuideSubscription-backed guide records

private typealias GuideSubscriptionRecord = (guideRecordId: String, subscription: GuideSubscription)

extension TodoRepository {

    func fetchGuides(familyId: String) async throws -> [GuideRecord] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("guideSubscriptions")
            .getDocuments()

        let rows = snapshot.documents.compactMap { doc in
            guideSubscriptionRecordFromDocument(id: doc.documentID, data: doc.data())
        }

        return Dictionary(grouping: rows, by: { $0.guideRecordId })
            .values
            .compactMap { rows in
                guideRecordFromSubscriptions(
                    guideDocumentId: rows[0].guideRecordId,
                    subscriptions: rows.map(\.subscription)
                )
            }
            .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }

    private func guideSubscriptionRecordFromDocument(id: String, data: [String: Any]) -> GuideSubscriptionRecord? {
        guard let subscription = guideSubscriptionFromDocument(id: id, data: data) else { return nil }
        return (data["guide_document_id"] as? String ?? id, subscription)
    }

    private func guideSubscriptionFromDocument(id: String, data: [String: Any]) -> GuideSubscription? {
        guard let sourceGuideId = data["guide_id"] as? String,
              let subjectKindRaw = data["subject_kind"] as? String,
              let subjectKind = SubjectKind(rawValue: subjectKindRaw),
              let guideVersion = data["guide_version"] as? Int else { return nil }

        return GuideSubscription(
            id: id,
            guideId: sourceGuideId,
            subjectKind: subjectKind,
            subjectMemberId: data["subject_member_id"] as? String,
            anchorRef: decodeAnchorRef(data["anchor_ref"]),
            guideVersion: guideVersion,
            startedAt: (data["started_at"] as? Timestamp)?.dateValue()
                ?? (data["created_at"] as? Timestamp)?.dateValue()
                ?? Date(timeIntervalSince1970: 0),
            unsubscribedAt: (data["unsubscribed_at"] as? Timestamp)?.dateValue(),
            pendingUpgradeTo: data["pending_upgrade_to"] as? Int,
            approvedAt: (data["approved_at"] as? Timestamp)?.dateValue()
        )
    }

    private func guideRecordFromSubscriptions(
        guideDocumentId: String,
        subscriptions: [GuideSubscription]
    ) -> GuideRecord? {
        guard let first = subscriptions.first,
              let anchorKind = first.anchorRef?.kind else { return nil }
        let memberValues = subscriptions.compactMap(\.subjectMemberId)
        let unsubscribedAt = subscriptions.allSatisfy { $0.unsubscribedAt != nil }
            ? subscriptions.compactMap(\.unsubscribedAt).max()
            : nil
        return GuideRecord(
            id: guideDocumentId,
            sourceGuideId: first.guideId,
            anchorType: AnchorType(anchorKind: anchorKind),
            assignedMemberIds: memberValues,
            guideVersion: subscriptions.map(\.guideVersion).max() ?? first.guideVersion,
            createdAt: subscriptions.map(\.startedAt).min(),
            updatedAt: subscriptions.compactMap(\.approvedAt).max(),
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: subscriptions.compactMap(\.pendingUpgradeTo).first,
            subscriptions: subscriptions
        )
    }
}
