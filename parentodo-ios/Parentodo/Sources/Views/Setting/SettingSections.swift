import SwiftUI

// MARK: - Figma 1:4416 card primitives

enum SettingSectionLayout {
    static let titleRowHeight: CGFloat = 26
    static let addButtonSide: CGFloat = 18
    static let avatarSize: CGFloat = 32
    static let rowHeight = DSControlHeight.row
    static let capsuleWidth: CGFloat = 64
    static let capsuleHeight: CGFloat = 40
    static let orderButtonSide: CGFloat = 32
    static let compactTextSpacing: CGFloat = 2
}

struct SettingSectionCard<Header: View, Rows: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapXs) {
            header
                .frame(minHeight: SettingSectionLayout.titleRowHeight)
            rows
        }
        .padding(.horizontal, DSSpacing.componentPaddingXMd)
        .padding(.vertical, DSSpacing.gapSm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous)
                .fill(Color.onboardingSurfaceElevated)
        )
    }
}

struct SettingTitleRow<Trailing: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: DSSpacing.gapSm) {
            Text(title)
                .font(.zenMaru(14, relativeTo: .body))
                .foregroundColor(Color.onboardingBodyText)
            Spacer()
            trailing
        }
    }
}

struct SettingCountLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.zenMaru(16, relativeTo: .body))
            .foregroundColor(Color.onboardingMutedInk)
    }
}

struct SettingAddPillButton: View {
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .parentodoFont(11, weight: .bold)
                .foregroundColor(Color.onboardingPrimaryActionForeground)
                .frame(
                    width: SettingSectionLayout.addButtonSide,
                    height: SettingSectionLayout.addButtonSide
                )
                .background(Circle().fill(Color.onboardingPrimaryActionBackground))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct SettingActionCapsule: View {
    let title: String
    var isProminent: Bool = false
    var role: ButtonRole?
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Text(title)
                .font(.zenMaruMedium(14, relativeTo: .body))
                .foregroundColor(
                    isProminent ? Color.onboardingPrimaryActionForeground : Color.onboardingBodyText
                )
                .padding(.horizontal, DSSpacing.componentPaddingYSm)
                .frame(
                    minWidth: SettingSectionLayout.capsuleWidth,
                    minHeight: SettingSectionLayout.capsuleHeight
                )
                .background(
                    Capsule().fill(
                        isProminent ? Color.onboardingPrimaryActionBackground : Color.onboardingFillMuted
                    )
                )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct SettingOrderButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .parentodoFont(13, weight: .semibold)
                .foregroundColor(Color.onboardingMutedInk)
                .frame(
                    width: SettingSectionLayout.orderButtonSide,
                    height: SettingSectionLayout.orderButtonSide
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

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
        SettingSectionCard(
            header: {
                SettingTitleRow(
                    title: AppStrings.settings("settings.family.title", defaultValue: "Family"),
                    trailing: {
                        SettingCountLabel(text: "\(members.count)")
                        SettingAddPillButton(
                            accessibilityLabel: AppStrings.settings(
                                "settings.invite.accessibility_label",
                                defaultValue: "Invite a family member"
                            ),
                            accessibilityIdentifier: "setting-add-member",
                            action: onInvite
                        )
                        .disabled(isCreatingInvite)
                    }
                )
            },
            rows: {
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
        )
    }
}

private struct SettingFamilyMemberRow: View {
    let member: FamilyMemberInfo
    let actionTitle: String
    let onRestore: (FamilyMemberInfo) -> Void
    let currentUserID: String?
    let onLeave: (FamilyMemberInfo) -> Void
    let onArchive: (FamilyMemberInfo) -> Void
    let onSaveBirthDate: (FamilyMemberInfo, Date) -> Void

    @State private var isEditingBirthDate = false

    var body: some View {
        HStack(spacing: DSSpacing.gapMd) {
            AvatarImageView(style: member.avatarStyle, size: SettingSectionLayout.avatarSize)

            VStack(alignment: .leading, spacing: SettingSectionLayout.compactTextSpacing) {
                Text(member.name)
                    .font(.zenMaru(16, relativeTo: .body))
                    .foregroundColor(Color.onboardingHeadingText)
                    .lineLimit(1)
                if member.isArchived && !member.isParent {
                    Text(AppStrings.settings("settings.member.archived", defaultValue: "Archived"))
                        .font(.zenMaruRegular(12, relativeTo: .caption))
                        .foregroundColor(Color.onboardingSecondaryText)
                }
            }

            Spacer()
            if member.isChild && !member.isArchived {
                SettingOrderButton(
                    systemImage: "calendar",
                    accessibilityLabel: AppStrings.onboarding(
                        "onboarding.child_profile.date.birthday", defaultValue: "Birth date"
                    ),
                    accessibilityIdentifier: "setting-member-birth-date-\(member.id)"
                ) { isEditingBirthDate = true }
            }
            lifecycleButton
        }
        .frame(height: SettingSectionLayout.rowHeight)
        .sheet(isPresented: $isEditingBirthDate) {
            SettingBirthDateEditSheet(member: member, onSave: { onSaveBirthDate(member, $0) })
                .analyticsScreen(.sheetChildBirthDateEdit)
        }
    }

    @ViewBuilder
    private var lifecycleButton: some View {
        if member.isArchived && !member.isParent {
            SettingActionCapsule(
                title: AppStrings.settings("settings.member.restore", defaultValue: "Restore"),
                accessibilityIdentifier: "setting-member-restore-\(member.id)"
            ) {
                onRestore(member)
            }
        } else if !member.isParent || member.userId == currentUserID {
            SettingActionCapsule(
                title: actionTitle,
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

    var body: some View {
        NavigationStack {
            DatePicker(
                AppStrings.onboarding("onboarding.child_profile.date.birthday", defaultValue: "Birth date"),
                selection: $date,
                in: ...Date(),
                displayedComponents: .date
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .accessibilityIdentifier("setting-birth-date-picker")
            .padding(DSSpacing.componentPaddingXMd)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle(member.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppStrings.common("app.action.cancel", defaultValue: "Cancel")) { dismiss() }
                        .accessibilityIdentifier("setting-birth-date-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppStrings.common("app.action.save", defaultValue: "Save")) { onSave(date); dismiss() }
                        .accessibilityIdentifier("setting-birth-date-save")
                }
            }
        }
    }
}

struct SettingActiveGuidesSection: View {
    let rows: [SettingViewModel.GuidePresentationRow]
    let onUpgrade: (GuideRecord) -> Void
    let onRemove: (GuideRecord) -> Void

    var body: some View {
        SettingSectionCard(
            header: {
                SettingTitleRow(
                    title: AppStrings.settings("settings.active_guides.title", defaultValue: "Active Guides"),
                    trailing: {
                        SettingCountLabel(text: "\(rows.count)")
                    }
                )
            },
            rows: {
                ForEach(rows) { row in
                    HStack(spacing: DSSpacing.gapMd) {
                        Text(row.icon)
                            .parentodoFont(20)
                            .frame(width: SettingSectionLayout.avatarSize, height: SettingSectionLayout.avatarSize)

                        VStack(alignment: .leading, spacing: SettingSectionLayout.compactTextSpacing) {
                            Text(row.title)
                                .font(.zenMaru(16, relativeTo: .body))
                                .foregroundColor(Color.onboardingHeadingText)
                                .lineLimit(1)
                            Text(row.subjectSummary)
                                .font(.zenMaruRegular(12, relativeTo: .caption))
                                .foregroundColor(Color.onboardingSecondaryText)
                                .lineLimit(1)
                        }

                        Spacer()

                        if row.hasPendingUpgrade {
                            SettingActionCapsule(
                                title: AppStrings.settings("settings.guide.upgrade", defaultValue: "Upgrade"),
                                accessibilityIdentifier: "setting-guide-upgrade-\(row.record.id)"
                            ) {
                                onUpgrade(row.record)
                            }
                        }

                        SettingActionCapsule(
                            title: AppStrings.settings("settings.guide.remove", defaultValue: "Remove"),
                            role: .destructive,
                            accessibilityIdentifier: "setting-guide-remove-\(row.record.id)"
                        ) {
                            onRemove(row.record)
                        }
                    }
                    .frame(height: SettingSectionLayout.rowHeight)
                }
            }
        )
    }
}
