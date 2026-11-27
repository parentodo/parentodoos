import SwiftUI

extension SettingView {
    var settingsList: some View {
        ScrollView {
            VStack(spacing: DSSpacing.space28) {
                Text(AppStrings.settings("settings.title", defaultValue: "Settings"))
                    .dsText(.titlePage)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, DSSpacing.space8)
                SettingFamilySection(
                    members: store.members,
                    isCreatingInvite: viewModel?.isCreatingInvite ?? true,
                    currentUserID: appState.currentUserUID,
                    memberActionTitle: memberLifecycleActionTitle,
                    onInvite: { viewModel?.createAndShareInvite() },
                    onRestore: { member in
                        Task { await restoreMember(member) }
                    },
                    onLeave: { member in
                        Task { await viewModel?.requestLeaveConfirmation(memberID: member.id) }
                    },
                    onArchive: { member in
                        Task { await archiveMember(member) }
                    },
                    onSaveBirthDate: { member, date in
                        Task { await updateBirthDate(member, to: date) }
                    }
                )
                .opacity(otherSectionOpacity)
                SettingActiveGuidesSection(
                    rows: activeGuideRows,
                    onUpgrade: { record in
                        Task { await approveGuideUpgrade(record) }
                    },
                    onRemove: { record in
                        Task { await unsubscribeGuide(record) }
                    }
                )
                .opacity(otherSectionOpacity)
                periodDisplaySection
                VStack(spacing: DSSpacing.space12) {
                    premiumPlanSection
                    backupSection
                    debugSection
                    logoutSection
                    deleteAccountSection
                }
                .opacity(otherSectionOpacity)
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.bottom, DSSpacing.space24)
        }
        .background(DSColor.surfacePage)
    }

    /// Spec §6.4: while the period order is edited, the other sections drop to 30% (Figma 1:4632).
    private var otherSectionOpacity: Double {
        isEditingPeriodOrder ? DSOpacity.disabled : 1
    }

    private var activeGuideRows: [SettingViewModel.GuidePresentationRow] {
        viewModel?.guidePresentationRows(
            records: store.activeGuides,
            availableGuides: store.availableGuides,
            membersById: store.membersById
        ) ?? []
    }

    private var premiumPlanSection: some View {
        SettingFooterLabel(
            title: AppStrings.settings("settings.premium_plan", defaultValue: "Premium Plan (Ad-Free)")
        )
    }

    private var backupSection: some View {
        Button {
            showBackupAlert = true
        } label: {
            SettingFooterLabel(title: AppStrings.settings("settings.backup.title", defaultValue: "Backup"))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("setting-backup")
    }

    @ViewBuilder
    private var debugSection: some View {
        #if DEBUG
        NavigationLink {
            DebugNotificationsView()
                .analyticsScreen(.pushSettingsDebug)
        } label: {
            SettingFooterLabel(
                title: AppStrings.settings(
                    "settings.debug.scheduled_notifications",
                    defaultValue: "Scheduled Notifications"
                )
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("debug-scheduled-notifications")
        #endif
    }

    @ViewBuilder
    private var logoutSection: some View {
        if let vm = viewModel {
            Button {
                Task { await vm.requestLogoutConfirmation() }
            } label: {
                SettingFooterLabel(
                    title: AppStrings.settings("settings.logout.title", defaultValue: "Log Out"),
                    ink: .accent
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setting-logout")
            .disabled(vm.isLoggingOut)
        }
    }

    @ViewBuilder
    private var deleteAccountSection: some View {
        if accountDeletionViewModel != nil {
            Button {
                showAccountDeletion = true
            } label: {
                SettingFooterLabel(
                    title: AppStrings.settings("settings.delete_account.title", defaultValue: "Delete Account"),
                    ink: .accent
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setting-delete-account")
        }
    }

    private func memberLifecycleActionTitle(_ member: FamilyMemberInfo) -> String {
        member.isParent && member.userId == appState.currentUserUID
            ? AppStrings.settings("settings.member.leave", defaultValue: "Leave")
            : AppStrings.settings("settings.member.archive", defaultValue: "Archive")
    }
}
