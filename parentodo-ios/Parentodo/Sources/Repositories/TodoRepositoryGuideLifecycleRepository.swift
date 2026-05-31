import Foundation
import FirebaseFirestore

// MARK: - Guide lifecycle operations

extension TodoRepository {

    /// Unsubscribe a guide subscription group and archive remaining active
    /// pending/open Todos. Terminal history (done/skipped) stays readable.
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        let familyRef = db.collection("family").document(familyId)
        let batch = db.batch()

        batch.updateData([
            "unsubscribed_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: familyRef.collection("guides").document(guide.id))

        let subscriptionDocs = try await familyRef.collection("guideSubscriptions")
            .whereField("guide_document_id", isEqualTo: guide.id)
            .getDocuments()
        for doc in subscriptionDocs.documents {
            batch.updateData([
                "unsubscribed_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: doc.reference)
        }

        let todoDocs = try await familyRef.collection("todos")
            .whereField("guide_id", isEqualTo: guide.id)
            .getDocuments()
        for doc in todoDocs.documents {
            guard let rawStatus = doc.data()["status"] as? String,
                  TodoStatus(rawValue: rawStatus)?.isActive == true else { continue }
            batch.updateData([
                "status": TodoStatus.archived.rawValue,
                "archived_at": FieldValue.serverTimestamp(),
                "archive_reason": "guideUnsubscribed",
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: doc.reference)
        }

        try await batch.commit()
    }

    /// Approve a pending guide version. Existing Phase-1 bundle data does not
    /// include alternate version payloads, so this updates lifecycle metadata
    /// and marks eligible pending non-pinned Todos with the approved version.
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        let familyRef = db.collection("family").document(familyId)
        let batch = db.batch()

        batch.updateData([
            "guide_version": toVersion,
            "pending_upgrade_to": NSNull(),
            "approved_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: familyRef.collection("guides").document(guide.id))

        let subscriptionDocs = try await familyRef.collection("guideSubscriptions")
            .whereField("guide_document_id", isEqualTo: guide.id)
            .getDocuments()
        for doc in subscriptionDocs.documents {
            batch.updateData([
                "guide_version": toVersion,
                "pending_upgrade_to": NSNull(),
                "approved_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: doc.reference)
        }

        let todoDocs = try await familyRef.collection("todos")
            .whereField("guide_id", isEqualTo: guide.id)
            .getDocuments()
        for doc in todoDocs.documents {
            let data = doc.data()
            guard let rawStatus = data["status"] as? String,
                  TodoStatus(rawValue: rawStatus)?.isActive == true,
                  !isPinnedShiftIntent(data["shift_intent"]) else { continue }
            batch.updateData([
                "guide_version": toVersion,
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: doc.reference)
        }

        try await batch.commit()
    }
}
