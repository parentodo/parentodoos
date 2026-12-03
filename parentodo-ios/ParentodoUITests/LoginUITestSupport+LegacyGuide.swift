import Foundation

struct LegacyGuideSeed {
    let memberId: String
    let subscriptionId: String
    let startTodoId: String
    let midTodoId: String
}

extension UITestEmulator {
    private static let legacyGuideDocumentId = "us_ca_kindergarten_launch"
    private static let legacyStartItemId = "ui-kindergarten-start"
    private static let legacyMidItemId = "ui-kindergarten-mid"

    /// Writes a legacy Guide subscription and two pending Guide Todos for the family
    /// the app just onboarded. v1 has no Guide UI, so a reloaded family only renders
    /// Guide Todos from documents the server already holds.
    static func seedLegacyGuideTodos() throws -> LegacyGuideSeed {
        guard let family = try listDocuments("family").first,
              let familyId = family["name"] as? String else {
            throw FixtureError.missingDocument("family")
        }
        let familyPath = "family/\(lastSegment(of: familyId))"
        let members = try listDocuments("\(familyPath)/members")
        guard let child = members.first(where: { doc in
            let fields = doc["fields"] as? [String: Any] ?? [:]
            return (fields["role"] as? [String: Any])?["stringValue"] as? String == "child"
        }), let childName = child["name"] as? String else {
            throw FixtureError.missingDocument("a child Member")
        }

        let memberId = lastSegment(of: childName)
        let subscriptionId = "\(legacyGuideDocumentId)__\(memberId)"
        let start = civilDay(offset: 0)
        let end = civilDay(offset: 7)
        let stamp = ["timestampValue": "\(start)T12:00:00.000Z"]
        try patchDocument(
            "\(familyPath)/guideSubscriptions/\(subscriptionId)",
            fields: legacyGuideSubscriptionFields(memberId: memberId, stamp: stamp)
        )

        let seed = LegacyGuideSeed(
            memberId: memberId,
            subscriptionId: subscriptionId,
            startTodoId: "\(subscriptionId)__\(legacyStartItemId)",
            midTodoId: "\(subscriptionId)__\(legacyMidItemId)"
        )
        let rows: [(String, String, String, Int)] = [
            (seed.startTodoId, legacyStartItemId, "Prepare kindergarten enrollment", 1),
            (seed.midTodoId, legacyMidItemId, "Meet the teacher", 2)
        ]
        for (todoId, itemId, title, sortOrder) in rows {
            try patchDocument(
                "\(familyPath)/todos/\(todoId)",
                fields: legacyGuideTodoFields(
                    subscriptionId: subscriptionId,
                    memberId: memberId,
                    itemId: itemId,
                    title: title,
                    sortOrder: sortOrder,
                    start: start,
                    end: end,
                    stamp: stamp
                )
            )
        }
        return seed
    }

    private static func legacyGuideSubscriptionFields(
        memberId: String,
        stamp: [String: Any]
    ) -> [String: Any] {
        [
            "guide_id": ["stringValue": legacyGuideDocumentId],
            "guide_document_id": ["stringValue": legacyGuideDocumentId],
            "subject_kind": ["stringValue": "member"],
            "subject_member_id": ["stringValue": memberId],
            "anchor_ref": ["mapValue": ["fields": [
                "owner_member_id": ["stringValue": memberId],
                "kind": ["stringValue": "school_entry_date"]
            ]]],
            "guide_version": ["integerValue": "1"],
            "subscribed_at": stamp,
            "unsubscribed_at": ["nullValue": NSNull()],
            "pending_upgrade_to": ["nullValue": NSNull()],
            "approved_at": ["nullValue": NSNull()],
            "created_at": stamp,
            "updated_at": stamp
        ]
    }

    private static func legacyGuideTodoFields(
        subscriptionId: String,
        memberId: String,
        itemId: String,
        title: String,
        sortOrder: Int,
        start: String,
        end: String,
        stamp: [String: Any]
    ) -> [String: Any] {
        [
            "guide_id": ["stringValue": legacyGuideDocumentId],
            "source_guide_id": ["stringValue": legacyGuideDocumentId],
            "source_guide_item_id": ["stringValue": itemId],
            "subscription_id": ["stringValue": subscriptionId],
            "guide_version": ["integerValue": "1"],
            "subject_kind": ["stringValue": "member"],
            "subject_member_id": ["stringValue": memberId],
            "anchor_ref": ["mapValue": ["fields": [
                "owner_member_id": ["stringValue": memberId],
                "kind": ["stringValue": "school_entry_date"]
            ]]],
            "anchor_offset": ["nullValue": NSNull()],
            "schedule_rule": ["mapValue": ["fields": [
                "calendar": ["stringValue": "gregorian"],
                "distance": ["mapValue": ["fields": ["day": ["integerValue": "0"]]]],
                "windowDuration": ["mapValue": ["fields": ["day": ["integerValue": "7"]]]]
            ]]],
            "shift_intent": ["mapValue": ["fields": ["kind": ["stringValue": "none"]]]],
            "task_type": ["stringValue": "pre_event_countdown"],
            "title": ["stringValue": title],
            "sort_order": ["integerValue": "\(sortOrder)"],
            "window_start": ["stringValue": start],
            "window_end": ["stringValue": end],
            "precision": ["stringValue": "week"],
            "status": ["stringValue": "pending"],
            "memo": ["nullValue": NSNull()],
            "completed_at": ["nullValue": NSNull()],
            "completed_by": ["nullValue": NSNull()],
            "occurred_on": ["nullValue": NSNull()],
            "archived_at": ["nullValue": NSNull()],
            "archived_by": ["nullValue": NSNull()],
            "deleted_at": ["nullValue": NSNull()],
            "pending_purge_at": ["nullValue": NSNull()],
            "previous_status": ["nullValue": NSNull()],
            "updated_by": ["nullValue": NSNull()],
            "created_at": stamp,
            "updated_at": stamp
        ]
    }
}
