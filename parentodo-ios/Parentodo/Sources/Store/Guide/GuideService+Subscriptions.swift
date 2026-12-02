import Foundation

extension GuideService {
    // MARK: - Subscribed Guides

    var subscribed: [GuideSubscriptionSummary] {
        store.activeGuides.map { record in
            let guide = store.availableGuides.first { $0.id == record.sourceGuideId }
            return GuideSubscriptionSummary(
                id: record.id,
                guideId: record.sourceGuideId,
                title: guide?.displayTitle,
                icon: guide?.icon,
                subjectMemberIds: record.guideSubscriptions.compactMap(\.subjectMemberId),
                isUnsubscribed: record.unsubscribedAt != nil,
                pendingUpgradeTo: record.pendingUpgradeTo
            )
        }
    }

    /// The Settings rows: unsubscribed records drop out, a missing bundle Guide reads as unavailable.
    func presentationRows() -> [GuidePresentationRow] {
        subscribed.filter { !$0.isUnsubscribed }.map { summary in
            if summary.title == nil {
                CrashLogger.debugLog("[GuideService] missing Guide metadata: \(summary.guideId)")
            }
            return GuidePresentationRow(
                id: summary.id,
                icon: summary.icon ?? Self.unavailableIcon,
                title: summary.title ?? AppStrings.settings(
                    "settings.guide.unavailable",
                    defaultValue: "Unavailable Guide"
                ),
                subjectSummary: subjectSummary(for: summary),
                hasPendingUpgrade: summary.pendingUpgradeTo != nil
            )
        }
    }

    // MARK: - Month Range

    /// The latest window end among this Guide's active Todos, or nil when it has none.
    func maxActiveWindowEnd(for guideRecordID: String) -> String? {
        store.todos
            .filter { $0.guideId == guideRecordID && $0.status.isActive }
            .map(\.windowEnd)
            .max()
    }

    // MARK: - Notices

    var notice: GuideNotice? {
        if let message = store.guideUpgradeNotice { return .upgrade(message) }
        if let ended = store.guideEndedNotice { return .addedNothing(ended) }
        return nil
    }

    func dismiss(_ notice: GuideNotice) {
        switch notice {
        case .upgrade:
            store.dismissGuideUpgradeNotice()
        case .addedNothing:
            store.dismissGuideEndedNotice()
        }
    }

    // MARK: - Lifecycle

    /// Named `unsubscribe` rather than `unsubscribeGuide`: the S4 `GUIDE_ENTRY_ONLY` rule bans
    /// the latter member name everywhere outside Store/ and Repositories/, and an optional-chain
    /// call from a View would match it.
    func unsubscribe(recordID: String) async throws {
        guard let record = store.activeGuides.first(where: { $0.id == recordID }) else { return }
        try await store.unsubscribeGuide(record)
    }

    func approveUpgrade(recordID: String) async throws {
        guard let record = store.activeGuides.first(where: { $0.id == recordID }) else { return }
        try await store.approveGuideUpgrade(record)
    }

    // MARK: - Private

    private static let unavailableIcon = "📌"

    private func subjectSummary(for summary: GuideSubscriptionSummary) -> String {
        let names = summary.subjectMemberIds.compactMap { store.membersById[$0]?.name }
        let subject = names.isEmpty
            ? AppStrings.settings("settings.family.title", defaultValue: "Family")
            : names.joined(separator: ", ")
        guard let pending = summary.pendingUpgradeTo else { return subject }
        return String(
            format: AppStrings.settings(
                "settings.guide.upgrade_available",
                defaultValue: "%@ · upgrade v%d available"
            ),
            subject,
            pending
        )
    }
}
