import Foundation

extension SettingViewModel {
    func guidePresentationRows(
        records: [GuideRecord],
        availableGuides: [Guide],
        membersById: [String: FamilyMemberInfo]
    ) -> [GuidePresentationRow] {
        records.filter { $0.unsubscribedAt == nil }.map { record in
            let guide = availableGuides.first { $0.id == record.sourceGuideId }
            if guide == nil {
                CrashLogger.debugLog(
                    "[SettingViewModel] missing Guide metadata: \(record.sourceGuideId)"
                )
            }
            return GuidePresentationRow(
                id: record.id,
                record: record,
                icon: guide?.icon ?? "📌",
                title: guide?.displayTitle ?? AppStrings.localized(
                    "settings.guide.unavailable",
                    defaultValue: "Unavailable Guide"
                ),
                subjectSummary: guideSubjectSummary(
                    record,
                    membersById: membersById
                ),
                hasPendingUpgrade: record.pendingUpgradeTo != nil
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
            ? AppStrings.localized("settings.family.title", defaultValue: "Family")
            : names.joined(separator: ", ")
        guard let pending = record.pendingUpgradeTo else { return subject }
        return String(
            format: AppStrings.localized(
                "settings.guide.upgrade_available",
                defaultValue: "%@ · upgrade v%d available"
            ),
            subject,
            pending
        )
    }
}
