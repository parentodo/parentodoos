import SwiftUI

extension SettingView {
    var settingsList: some View {
        ScrollView {
            VStack(spacing: DSSpacing.space28) {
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
                SettingActiveGuidesSection(
                    rows: activeGuideRows,
                    onUpgrade: { record in
                        Task { await approveGuideUpgrade(record) }
                    },
                    onRemove: { record in
                        Task { await unsubscribeGuide(record) }
                    }
                )
                periodDisplaySection
                premiumPlanSection
                backupSection
                debugSection
                logoutSection
            }
            .padding(.horizontal, DSSpacing.space24)
            .padding(.bottom, DSSpacing.space24)
        }
        .background(DSColor.surfacePage)
    }

    private var activeGuideRows: [SettingViewModel.GuidePresentationRow] {
        viewModel?.guidePresentationRows(
            records: store.activeGuides,
            availableGuides: store.availableGuides,
            membersById: store.membersById
        ) ?? []
    }

    private var premiumPlanSection: some View {
        SettingSectionCard(
            header: { EmptyView() },
            rows: {
                HStack(spacing: DSSpacing.space12) {
                    Image(systemName: "star.fill")
                        .symbolFont(20)
                        .foregroundColor(.yellow)
                        .accessibilityHidden(true)

                    Text(AppStrings.settings("settings.premium_plan", defaultValue: "Premium Plan (Ad-Free)"))
                        .font(.zenMaru(DSFont.body, relativeTo: .body))
                        .foregroundColor(DSColor.inkHeading)

                    Spacer()
                }
                .frame(height: DSControlHeight.row)
            }
        )
    }

    private var backupSection: some View {
        SettingSectionCard(
            header: { EmptyView() },
            rows: {
                Button {
                    showBackupAlert = true
                } label: {
                    HStack {
                        Text(AppStrings.settings("settings.backup.title", defaultValue: "Backup"))
                            .font(.zenMaru(DSFont.body, relativeTo: .body))
                            .foregroundColor(DSColor.inkHeading)
                        Spacer()
                    }
                    .frame(height: DSControlHeight.row)
                }
                .accessibilityIdentifier("setting-backup")
            }
        )
    }

    @ViewBuilder
    private var debugSection: some View {
        #if DEBUG
        SettingSectionCard(
            header: { EmptyView() },
            rows: {
                NavigationLink {
                    DebugNotificationsView()
                        .analyticsScreen(.pushSettingsDebug)
                } label: {
                    HStack(spacing: DSSpacing.space12) {
                        Image(systemName: "bell.badge")
                            .symbolFont(16)
                            .foregroundColor(DSColor.inkHeading)
                            .accessibilityHidden(true)
                        Text(
                            AppStrings.settings(
                                "settings.debug.scheduled_notifications",
                                defaultValue: "Scheduled Notifications"
                            )
                        )
                        .font(.zenMaru(DSFont.body, relativeTo: .body))
                        .foregroundColor(DSColor.inkHeading)
                    }
                    .frame(height: DSControlHeight.row)
                }
                .accessibilityIdentifier("debug-scheduled-notifications")
            }
        )
        #endif
    }

    @ViewBuilder
    private var logoutSection: some View {
        if let vm = viewModel {
            SettingSectionCard(
                header: { EmptyView() },
                rows: {
                    Button(role: .destructive) {
                        Task { await vm.requestLogoutConfirmation() }
                    } label: {
                        HStack {
                            Text(AppStrings.settings("settings.logout.title", defaultValue: "Log Out"))
                                .font(.zenMaru(DSFont.body, relativeTo: .body))
                                .foregroundColor(DSColor.inkAccent)
                            Spacer()
                        }
                        .frame(height: DSControlHeight.row)
                    }
                    .accessibilityIdentifier("setting-logout")
                    .disabled(vm.isLoggingOut)
                }
            )
        }
    }

    private func memberLifecycleActionTitle(_ member: FamilyMemberInfo) -> String {
        member.isParent && member.userId == appState.currentUserUID
            ? AppStrings.settings("settings.member.leave", defaultValue: "Leave")
            : AppStrings.settings("settings.member.archive", defaultValue: "Archive")
    }
}
