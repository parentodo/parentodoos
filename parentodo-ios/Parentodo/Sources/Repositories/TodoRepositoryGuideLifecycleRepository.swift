import Foundation
import FirebaseFirestore

// MARK: - Guide lifecycle operations

extension TodoRepository {

    /// Unsubscribe a guide subscription group without cascading into Todo
    /// lifecycle. Integration scenarios keep pending Todos visible/history-safe
    /// and create only missing gap Todos on a later resubscribe path.
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        guard let api = lifecycleAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        for subscription in guide.guideSubscriptions {
            guard let memberId = subscription.subjectMemberId else { continue }
            try await api.unsubscribeGuide(
                guideId: subscription.guideId,
                subjectMemberId: memberId,
                expectedSubscriptionUpdatedAt: nil
            )
        }
        markMutationPersistenceStartedForTesting()
    }

    /// Approve a pending guide version and migrate eligible active rule Todos
    /// to the approved payload in-place.
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        guard TodoRepositoryGuideUpgradePayloadProvider.load(guide.sourceGuideId, toVersion) != nil else {
            throw GuideUpgradeMigrationError.missingApprovedPayload(
                guideId: guide.sourceGuideId,
                version: toVersion
            )
        }
        guard let api = lifecycleAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        for subscription in guide.guideSubscriptions {
            guard let memberId = subscription.subjectMemberId else { continue }
            try await api.upgradeGuide(
                guideId: subscription.guideId,
                subjectMemberId: memberId,
                toVersion: toVersion,
                expectedSubscriptionUpdatedAt: nil
            )
        }
        markMutationPersistenceStartedForTesting()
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
        if let currentItem, !hasMaterialGuideItemChange(currentItem: currentItem, approvedItem: approvedItem) {
            return .noChange
        }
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
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "previous_status": rawStatus == TodoStatus.open.rawValue
                ? TodoStatus.pending.rawValue
                : rawStatus,
            "pending_purge_at": Calendar(identifier: .gregorian)
                .date(byAdding: .day, value: 30, to: Date()) ?? Date(),
            "updated_at": FieldValue.serverTimestamp()
        ]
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

    private func hasMaterialGuideItemChange(currentItem: GuideItem, approvedItem: GuideItem) -> Bool {
        currentItem.title != approvedItem.title
            || currentItem.scheduleRule != approvedItem.scheduleRule
            || currentItem.sortOrder != approvedItem.sortOrder
            || currentItem.taskType != approvedItem.taskType
    }

    private func guideUpgradeCurrentGuide(from candidate: Guide?, approvedGuide: Guide) -> Guide? {
        guard let candidate else { return nil }
        return guideUpgradeHasMaterialPublicationChange(candidate, approvedGuide) ? candidate : nil
    }

    func guideUpgradeHasMaterialPublicationChange(_ lhs: Guide, _ rhs: Guide) -> Bool {
        lhs.items.map(guideUpgradePublicationKey) != rhs.items.map(guideUpgradePublicationKey)
    }

    private func guideUpgradePublicationKey(_ item: GuideItem) -> GuideUpgradePublicationKey {
        GuideUpgradePublicationKey(
            id: item.id,
            title: item.title,
            scheduleRule: item.scheduleRule,
            sortOrder: item.sortOrder,
            taskType: item.taskType
        )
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
    let title: String
    let scheduleRule: ScheduleRule
    let sortOrder: Int
    let taskType: TaskType?
}


enum GuideUpgradeTodoMigration {
    case noChange
    case update([String: Any])
    case archive([String: Any])
}
