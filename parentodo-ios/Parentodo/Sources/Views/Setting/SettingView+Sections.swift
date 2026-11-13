import SwiftUI

extension SettingView {
    var settingsList: some View {
        ScrollView {
            VStack(spacing: DSSpacing.settingsSectionGap) {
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
            .padding(.horizontal, DSSpacing.screenMarginFrame)
            .padding(.bottom, DSSpacing.gapXl)
        }
        .background(Color.onboardingSurface)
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
                HStack(spacing: DSSpacing.gapMd) {
                    Image(systemName: "star.fill")
                        .parentodoFont(20)
                        .foregroundColor(.yellow)

                    Text(AppStrings.settings("settings.premium_plan", defaultValue: "Premium Plan (Ad-Free)"))
                        .font(.zenMaru(16, relativeTo: .body))
                        .foregroundColor(Color.onboardingHeadingText)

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
                            .font(.zenMaru(16, relativeTo: .body))
                            .foregroundColor(Color.onboardingHeadingText)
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
                    HStack(spacing: DSSpacing.gapMd) {
                        Image(systemName: "bell.badge")
                            .parentodoFont(16)
                            .foregroundColor(Color.onboardingHeadingText)
                        Text(
                            AppStrings.settings(
                                "settings.debug.scheduled_notifications",
                                defaultValue: "Scheduled Notifications"
                            )
                        )
                        .font(.zenMaru(16, relativeTo: .body))
                        .foregroundColor(Color.onboardingHeadingText)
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
                                .font(.zenMaru(16, relativeTo: .body))
                                .foregroundColor(Color.onboardingError)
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
