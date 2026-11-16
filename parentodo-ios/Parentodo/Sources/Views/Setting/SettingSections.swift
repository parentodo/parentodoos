import SwiftUI

// MARK: - Sections

struct SettingFamilySection: View {
    let members: [FamilyMemberInfo]
    let isCreatingInvite: Bool
    let currentUserID: String?
    let memberActionTitle: (FamilyMemberInfo) -> String
    let onInvite: () -> Void
    let onRestore: (FamilyMemberInfo) -> Void
    let onLeave: (FamilyMemberInfo) -> Void
    let onArchive: (FamilyMemberInfo) -> Void
    let onSaveBirthDate: (FamilyMemberInfo, Date) -> Void

    var body: some View {
        VStack(spacing: 0) {
            DSSectionHeader(
                AppStrings.settings("settings.family.title", defaultValue: "Family"),
                detail: "\(members.count)",
                style: .setting,
                accessory: .add(
                    DSAction(
                        AppStrings.settings(
                            "settings.invite.accessibility_label",
                            defaultValue: "Invite a family member"
                        ),
                        accessibilityIdentifier: "setting-add-member",
                        perform: { onInvite() }
                    )
                )
            )
            .disabled(isCreatingInvite)
            ForEach(members) { member in
                SettingFamilyMemberRow(
                    member: member,
                    actionTitle: memberActionTitle(member),
                    onRestore: onRestore,
                    currentUserID: currentUserID,
                    onLeave: onLeave,
                    onArchive: onArchive,
                    onSaveBirthDate: onSaveBirthDate
                )
            }
        }
    }
}

private struct SettingFamilyMemberRow: View {
    private static let photoDiameter = DSAvatarSize.row.diameter - DSFeltWidth.avatar * 2

    let member: FamilyMemberInfo
    let actionTitle: String
    let onRestore: (FamilyMemberInfo) -> Void
    let currentUserID: String?
    let onLeave: (FamilyMemberInfo) -> Void
    let onArchive: (FamilyMemberInfo) -> Void
    let onSaveBirthDate: (FamilyMemberInfo, Date) -> Void

    @State private var isEditingBirthDate = false

    private var isArchivedChild: Bool { member.isArchived && !member.isParent }

    var body: some View {
        SettingDetailRow(
            title: member.name,
            detail: isArchivedChild
                ? AppStrings.settings("settings.member.archived", defaultValue: "Archived")
                : nil
        ) {
            DSAvatar(size: .row) {
                AvatarImageView(style: member.avatarStyle, size: Self.photoDiameter)
            }
        } trailing: {
            if member.isChild && !member.isArchived {
                DSButton(
                    icon: Image(systemName: "calendar"),
                    accessibilityLabel: AppStrings.onboarding(
                        "onboarding.child_profile.date.birthday", defaultValue: "Birth date"
                    ),
                    variant: .grey,
                    size: .small,
                    accessibilityIdentifier: "setting-member-birth-date-\(member.id)"
                ) { isEditingBirthDate = true }
            }
            lifecycleButton
        }
        .sheet(isPresented: $isEditingBirthDate) {
            SettingBirthDateEditSheet(member: member, onSave: { onSaveBirthDate(member, $0) })
                .analyticsScreen(.sheetChildBirthDateEdit)
        }
    }

    @ViewBuilder
    private var lifecycleButton: some View {
        if isArchivedChild {
            DSButton(
                AppStrings.settings("settings.member.restore", defaultValue: "Restore"),
                variant: .grey,
                size: .row,
                accessibilityIdentifier: "setting-member-restore-\(member.id)"
            ) {
                onRestore(member)
            }
        } else if !member.isParent || member.userId == currentUserID {
            DSButton(
                actionTitle,
                variant: .grey,
                size: .row,
                accessibilityIdentifier: member.isParent
                    ? "setting-member-leave-\(member.id)"
                    : "setting-member-archive-\(member.id)"
            ) {
                if member.isParent {
                    onLeave(member)
                } else {
                    onArchive(member)
                }
            }
        }
    }
}

private struct SettingBirthDateEditSheet: View {
    let member: FamilyMemberInfo
    let onSave: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(member: FamilyMemberInfo, onSave: @escaping (Date) -> Void) {
        self.member = member
        self.onSave = onSave
        _date = State(initialValue: member.birthDate ?? Date())
    }

    // Spec §6.12: no Figma frame for this sheet, so it takes the sheet chrome and bottom bar.
    var body: some View {
        DSBottomSheet(actions: [
            DSRoleAction(.secondary, DSAction(
                AppStrings.common("app.action.cancel", defaultValue: "Cancel"),
                accessibilityIdentifier: "setting-birth-date-cancel"
            ) { dismiss() }),
            DSRoleAction(.primary, DSAction(
                AppStrings.common("app.action.save", defaultValue: "Save"),
                accessibilityIdentifier: "setting-birth-date-save"
            ) { onSave(date); dismiss() })
        ]) {
            VStack(alignment: .leading, spacing: DSSpacing.space12) {
                Text(member.name)
                    .dsText(.titleSection)
                    .accessibilityAddTraits(.isHeader)
                DatePicker(
                    AppStrings.onboarding("onboarding.child_profile.date.birthday", defaultValue: "Birth date"),
                    selection: $date,
                    in: ...Date(),
                    displayedComponents: .date
                )
                .datePickerStyle(.wheel)
                .labelsHidden()
                .accessibilityIdentifier("setting-birth-date-picker")
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.top, DSSpacing.space36)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(DSColor.surfacePage)
        }
    }
}

struct SettingActiveGuidesSection: View {
    let rows: [SettingViewModel.GuidePresentationRow]
    let onUpgrade: (GuideRecord) -> Void
    let onRemove: (GuideRecord) -> Void

    var body: some View {
        VStack(spacing: 0) {
            DSSectionHeader(
                AppStrings.settings("settings.active_guides.title", defaultValue: "Active Guides"),
                detail: "\(rows.count)",
                style: .setting
            )
            ForEach(rows) { row in
                SettingDetailRow(title: row.title, detail: row.subjectSummary) {
                    DSThumbnail(size: .guide) {
                        Text(row.icon)
                            .symbolFont(DSGlyphSize.regular)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(DSColor.fillMuted)
                            .accessibilityHidden(true)
                    }
                } trailing: {
                    if row.hasPendingUpgrade {
                        DSButton(
                            AppStrings.settings("settings.guide.upgrade", defaultValue: "Upgrade"),
                            variant: .grey,
                            size: .row,
                            accessibilityIdentifier: "setting-guide-upgrade-\(row.record.id)"
                        ) {
                            onUpgrade(row.record)
                        }
                    }
                    DSButton(
                        AppStrings.settings("settings.guide.remove", defaultValue: "Remove"),
                        variant: .greyAccent,
                        size: .row,
                        accessibilityIdentifier: "setting-guide-remove-\(row.record.id)"
                    ) {
                        onRemove(row.record)
                    }
                }
            }
        }
    }
}
