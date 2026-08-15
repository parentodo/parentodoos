import SwiftUI

struct SettingFamilySection: View {
    let members: [FamilyMemberInfo]
    let isCreatingInvite: Bool
    let currentUserID: String?
    let memberActionTitle: (FamilyMemberInfo) -> String
    let onInvite: () -> Void
    let onRestore: (FamilyMemberInfo) -> Void
    let onLeave: (FamilyMemberInfo) -> Void
    let onArchive: (FamilyMemberInfo) -> Void

    var body: some View {
        Section {
            ForEach(members) { member in
                SettingFamilyMemberRow(
                    member: member,
                    actionTitle: memberActionTitle(member),
                    onRestore: onRestore,
                    currentUserID: currentUserID,
                    onLeave: onLeave,
                    onArchive: onArchive
                )
            }
        } header: {
            HStack {
                Text(AppStrings.localized("settings.family.title", defaultValue: "Family"))
                Spacer()
                Button(action: onInvite) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundColor(.parentodoPinkDark)
                }
                .disabled(isCreatingInvite)
                .accessibilityLabel(
                    AppStrings.localized(
                        "settings.invite.accessibility_label",
                        defaultValue: "Invite a family member"
                    )
                )
            }
        }
    }
}

private struct SettingFamilyMemberRow: View {
    private enum Layout {
        static let avatarSize: CGFloat = 40
        static let iconTextSpacing: CGFloat = 2
        static let rowVerticalPadding: CGFloat = 4
    }

    let member: FamilyMemberInfo
    let actionTitle: String
    let onRestore: (FamilyMemberInfo) -> Void
    let currentUserID: String?
    let onLeave: (FamilyMemberInfo) -> Void
    let onArchive: (FamilyMemberInfo) -> Void

    var body: some View {
        HStack(spacing: DSSpacing.gapMd) {
            AvatarImageView(style: member.avatarStyle, size: Layout.avatarSize)

            VStack(alignment: .leading, spacing: Layout.iconTextSpacing) {
                Text(member.name)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.parentodoText)
                if member.isArchived && !member.isParent {
                    Text(AppStrings.localized("settings.member.archived", defaultValue: "Archived"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()
            lifecycleButton
        }
        .padding(.vertical, Layout.rowVerticalPadding)
    }

    @ViewBuilder
    private var lifecycleButton: some View {
        if member.isArchived && !member.isParent {
            Button(AppStrings.localized("settings.member.restore", defaultValue: "Restore")) {
                onRestore(member)
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.parentodoPinkDark)
        } else if !member.isParent || member.userId == currentUserID {
            Button(actionTitle) {
                if member.isParent {
                    onLeave(member)
                } else {
                    onArchive(member)
                }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.parentodoPinkDark)
        }
    }
}

struct SettingActiveGuidesSection: View {
    private enum Layout {
        static let iconFrameSize: CGFloat = 32
        static let textSpacing: CGFloat = 2
    }

    let rows: [SettingViewModel.GuidePresentationRow]
    let onUpgrade: (GuideRecord) -> Void
    let onRemove: (GuideRecord) -> Void

    var body: some View {
        Section(AppStrings.localized("settings.active_guides.title", defaultValue: "Active Guides")) {
            ForEach(rows) { row in
                HStack(spacing: DSSpacing.gapMd) {
                    Text(row.icon)
                        .font(.system(size: 20))
                        .frame(width: Layout.iconFrameSize, height: Layout.iconFrameSize)

                    VStack(alignment: .leading, spacing: Layout.textSpacing) {
                        Text(row.title)
                            .font(.system(size: 16))
                            .foregroundColor(.parentodoText)
                        Text(row.subjectSummary)
                            .font(.body)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    if row.hasPendingUpgrade {
                        Button(AppStrings.localized("settings.guide.upgrade", defaultValue: "Upgrade")) {
                            onUpgrade(row.record)
                        }
                        .font(.system(size: 14))
                        .foregroundColor(.parentodoPinkDark)
                    }

                    Button(AppStrings.localized("settings.guide.remove", defaultValue: "Remove"), role: .destructive) {
                        onRemove(row.record)
                    }
                    .font(.system(size: 14))
                }
            }
        }
    }
}
