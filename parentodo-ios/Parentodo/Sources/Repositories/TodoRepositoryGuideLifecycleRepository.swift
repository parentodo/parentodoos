import Foundation
import FirebaseFirestore

// MARK: - Guide lifecycle operations

extension TodoRepository {

    /// Unsubscribe a guide subscription group and archive remaining active
    /// pending/open Todos. Terminal history (done/skipped) stays readable.
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        let familyRef = db.collection("family").document(familyId)
        let batch = db.batch()

        for subscription in guide.guideSubscriptions {
            batch.updateData([
                "unsubscribed_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: familyRef.collection("guideSubscriptions").document(subscription.id))

            let todoDocs = try await familyRef.collection("todos")
                .whereField("subscription_id", isEqualTo: subscription.id)
                .getDocuments()
            for doc in todoDocs.documents {
                guard let rawStatus = doc.data()["status"] as? String,
                      TodoStatus(rawValue: rawStatus)?.isActive == true else { continue }
                batch.updateData([
                    "status": TodoStatus.archived.rawValue,
                    "archived_at": FieldValue.serverTimestamp(),
                    "archived_by": "system",
                    "archive_reason": "guideUnsubscribed",
                    "previous_status": rawStatus == TodoStatus.open.rawValue
                        ? TodoStatus.pending.rawValue
                        : rawStatus,
                    "updated_at": FieldValue.serverTimestamp()
                ], forDocument: doc.reference)
            }
        }

        try await batch.commit()
    }

    /// Approve a pending guide version and migrate eligible active rule Todos
    /// to the approved payload in-place.
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        let loadGuidePayload = TodoRepositoryGuideUpgradePayloadProvider.load
        guard let approvedGuide = loadGuidePayload(guide.sourceGuideId, toVersion) else {
            throw GuideUpgradeMigrationError.missingApprovedPayload(guideId: guide.sourceGuideId, version: toVersion)
        }
        let currentGuide = guideUpgradeCurrentGuide(
            from: loadGuidePayload(guide.sourceGuideId, guide.guideVersion),
            approvedGuide: approvedGuide
        )
        let familyRef = db.collection("family").document(familyId)
        let batch = db.batch()

        for subscription in guide.guideSubscriptions {
            batch.updateData([
                "guide_version": toVersion,
                "pending_upgrade_to": NSNull(),
                "approved_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: familyRef.collection("guideSubscriptions").document(subscription.id))

            let todoDocs = try await familyRef.collection("todos")
                .whereField("subscription_id", isEqualTo: subscription.id)
                .getDocuments()
            let anchorDate = try await guideUpgradeAnchorDate(
                familyRef: familyRef,
                subscription: subscription,
                approvedGuide: approvedGuide
            )
            let migrationContext = GuideUpgradeTodoMigrationContext(
                batch: batch,
                currentGuide: currentGuide,
                approvedGuide: approvedGuide,
                anchorDate: anchorDate,
                toVersion: toVersion
            )
            for doc in todoDocs.documents {
                try appendGuideUpgradeTodoMigration(doc: doc, context: migrationContext)
            }
        }

        try await batch.commit()
    }

    private func appendGuideUpgradeTodoMigration(
        doc: QueryDocumentSnapshot,
        context: GuideUpgradeTodoMigrationContext
    ) throws {
        let migration = try guideUpgradeTodoMigration(
            data: doc.data(),
            currentGuide: context.currentGuide,
            approvedGuide: context.approvedGuide,
            anchorDate: context.anchorDate,
            toVersion: context.toVersion
        )
        switch migration {
        case .noChange:
            return
        case .update(let fields), .archive(let fields):
            context.batch.updateData(fields, forDocument: doc.reference)
        }
    }

    func guideUpgradeTodoMigration(
        data: [String: Any],
        currentGuide: Guide?,
        approvedGuide: Guide,
        anchorDate: Date,
        toVersion: Int
    ) throws -> GuideUpgradeTodoMigration {
        guard let rawStatus = data["status"] as? String,
              TodoStatus(rawValue: rawStatus)?.isActive == true,
              !isPinnedShiftIntent(data["shift_intent"]),
              let sourceItemId = data["source_guide_item_id"] as? String
        else { return .noChange }

        let currentItem = currentGuide?.items.first { $0.id == sourceItemId }
        guard let approvedItem = approvedGuide.items.first(where: { $0.id == sourceItemId }) else {
            guard !shouldPreserveUserModifiedGuideTodo(data: data, currentItem: currentItem) else { return .noChange }
            return .archive(guideRuleRemovedMigrationFields(rawStatus: rawStatus))
        }

        guard !shouldPreserveUserModifiedGuideTodo(data: data, currentItem: currentItem) else { return .noChange }
        return .update(try guideUpgradeTodoFields(
            data: data,
            approvedItem: approvedItem,
            currentItem: currentItem,
            anchorDate: anchorDate,
            toVersion: toVersion
        ))
    }

    private func guideRuleRemovedMigrationFields(rawStatus: String) -> [String: Any] {
        [
            "status": TodoStatus.archived.rawValue,
            "archived_at": FieldValue.serverTimestamp(),
            "archived_by": "system",
            "archive_reason": "guideRuleRemoved",
            "previous_status": rawStatus == TodoStatus.open.rawValue
                ? TodoStatus.pending.rawValue
                : rawStatus,
            "updated_at": FieldValue.serverTimestamp()
        ]
    }

    private func guideUpgradeAnchorDate(
        familyRef: DocumentReference,
        subscription: GuideSubscription,
        approvedGuide: Guide
    ) async throws -> Date {
        let memberId = subscription.anchorRef?.memberId ?? subscription.subjectMemberId
        guard let memberId else { throw GuideUpgradeMigrationError.missingAnchorMember }
        let memberDoc = try await familyRef.collection("members").document(memberId).getDocument()
        guard let data = memberDoc.data(),
              let birthDate = (data["birth_date"] as? Timestamp)?.dateValue() else {
            throw GuideUpgradeMigrationError.missingAnchorDate(memberId: memberId)
        }
        return ScheduleResolver.resolveAnchorDate(
            anchorType: approvedGuide.anchorType,
            birthDate: birthDate,
            isBorn: data["is_born"] as? Bool ?? true,
            schoolSystem: approvedGuide.schoolSystem
        )
    }

    private func guideUpgradeTodoFields(
        data: [String: Any],
        approvedItem: GuideItem,
        currentItem: GuideItem?,
        anchorDate: Date,
        toVersion: Int
    ) throws -> [String: Any] {
        var window = ScheduleResolver.resolve(anchor: anchorDate, rule: approvedItem.scheduleRule)
        if case .relativeOffset(let offset) = decodeShiftIntent(data["shift_intent"]) {
            try ScheduleShiftService.validateShiftOffset(offset)
            window = ResolvedWindow(
                windowStart: ScheduleShiftService.addOffset(offset, to: window.windowStart),
                windowEnd: ScheduleShiftService.addOffset(offset, to: window.windowEnd),
                precision: window.precision,
                dueAt: nil
            )
        }

        var fields: [String: Any] = [
            "title": approvedItem.title,
            "guide_version": toVersion,
            "window_start": window.windowStart,
            "window_end": window.windowEnd,
            "precision": window.precision.rawValue,
            "updated_at": FieldValue.serverTimestamp()
        ]
        fields["task_type"] = approvedItem.taskType?.rawValue as Any? ?? NSNull()
        if let ruleData = encodeScheduleRule(approvedItem.scheduleRule) {
            fields["schedule_rule"] = ruleData
        }
        if shouldRestampRuleSortOrder(data: data, currentItem: currentItem) {
            fields["sort_order"] = approvedItem.sortOrder
        }
        return fields
    }

    private func shouldPreserveUserModifiedGuideTodo(data: [String: Any], currentItem: GuideItem?) -> Bool {
        guard let currentItem else { return false }
        return hasUserModifiedTitle(data: data, currentItem: currentItem)
            || hasUserModifiedScheduleRule(data: data, currentItem: currentItem)
            || hasUserModifiedTaskType(data: data, currentItem: currentItem)
    }

    private func hasUserModifiedTitle(data: [String: Any], currentItem: GuideItem) -> Bool {
        guard let title = data["title"] as? String else { return false }
        return title != currentItem.title
    }

    private func hasUserModifiedScheduleRule(data: [String: Any], currentItem: GuideItem) -> Bool {
        guard let scheduleRule = decodeScheduleRule(data["schedule_rule"]) else { return false }
        return scheduleRule != currentItem.scheduleRule
    }

    private func hasUserModifiedTaskType(data: [String: Any], currentItem: GuideItem) -> Bool {
        let taskType = (data["task_type"] as? String).flatMap(TaskType.init(rawValue:))
        return taskType != currentItem.taskType
    }

    private func shouldRestampRuleSortOrder(data: [String: Any], currentItem: GuideItem?) -> Bool {
        guard let currentItem else { return true }
        return data["sort_order"] as? Int == currentItem.sortOrder
    }

    private func guideUpgradeCurrentGuide(from candidate: Guide?, approvedGuide: Guide) -> Guide? {
        guard let candidate else { return nil }
        return hasSamePublication(candidate, approvedGuide) ? nil : candidate
    }

    private func hasSamePublication(_ lhs: Guide, _ rhs: Guide) -> Bool {
        lhs.items.map(guideUpgradePublicationKey) == rhs.items.map(guideUpgradePublicationKey)
    }

    private func guideUpgradePublicationKey(_ item: GuideItem) -> GuideUpgradePublicationKey {
        GuideUpgradePublicationKey(
            id: item.id,
            scheduleRule: item.scheduleRule,
            sortOrder: item.sortOrder,
            taskType: item.taskType
        )
    }
}

private enum GuideUpgradeMigrationError: LocalizedError {
    case missingApprovedPayload(guideId: String, version: Int)
    case missingAnchorMember
    case missingAnchorDate(memberId: String)

    var errorDescription: String? {
        switch self {
        case .missingApprovedPayload(let guideId, let version):
            return "Approved guide version \(version) is unavailable for guide \(guideId)."
        case .missingAnchorMember:
            return "This guide subscription is missing the member needed to migrate its schedule."
        case .missingAnchorDate(let memberId):
            return "Member \(memberId) is missing the anchor date needed to migrate this guide."
        }
    }
}

private struct GuideUpgradePublicationKey: Equatable {
    let id: String
    let scheduleRule: ScheduleRule
    let sortOrder: Int
    let taskType: TaskType?
}

private struct GuideUpgradeTodoMigrationContext {
    let batch: WriteBatch
    let currentGuide: Guide?
    let approvedGuide: Guide
    let anchorDate: Date
    let toVersion: Int
}

enum GuideUpgradeTodoMigration {
    case noChange
    case update([String: Any])
    case archive([String: Any])
}
