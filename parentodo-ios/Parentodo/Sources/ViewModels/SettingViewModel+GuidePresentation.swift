import Foundation

extension SettingViewModel {
    func guidePresentationRows(
        subscriptions: [GuideSubscriptionSummary],
        membersById: [String: FamilyMemberInfo]
    ) -> [GuidePresentationRow] {
        subscriptions.map { summary in
            let record = summary.record
            if summary.guide == nil {
                CrashLogger.debugLog(
                    "[SettingViewModel] missing Guide metadata: \(record.sourceGuideId)"
                )
            }
            return GuidePresentationRow(
                id: record.id,
                record: record,
                icon: summary.guide?.icon ?? "📌",
                title: summary.guide?.displayTitle ?? AppStrings.settings(
                    "settings.guide.unavailable",
                    defaultValue: "Unavailable Guide"
                ),
                subjectSummary: guideSubjectSummary(
                    record,
                    membersById: membersById
                ),
                hasPendingUpgrade: summary.hasPendingUpgrade
            )
        }
    }

    private func guideSubjectSummary(
        _ record: GuideRecord,
        membersById: [String: FamilyMemberInfo]
    ) -> String {
        let names = record.guideSubscriptions.compactMap { subscription in
            subscription.subjectMemberId.flatMap { membersById[$0]?.name }
        }
        let subject = names.isEmpty
            ? AppStrings.settings("settings.family.title", defaultValue: "Family")
            : names.joined(separator: ", ")
        guard let pending = record.pendingUpgradeTo else { return subject }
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
