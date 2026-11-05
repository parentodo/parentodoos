import SwiftUI

private enum SettingViewLayout {
    // Figma 1:4416 adds a period order editor. Home still renders its sections
    // in TimeCategory.allCases order, so this key has no consumer yet.
    static let periodOrderKey = FamilyDataStore.homeCategoryOrderKey
}

struct SettingView: View {
    @Environment(AppState.self) private var appState
    @Environment(FamilyDataStore.self) private var store
    let authRepository: AuthRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol

    @State private var viewModel: SettingViewModel?
    @State private var showBackupAlert = false
    @State private var lifecycleError: String?
    @State var isEditingPeriodOrder = false
    @State var periodOrder: [TimeCategory] = []

    init(
        authRepository: AuthRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        userRepository: UserRepositoryProtocol
    ) {
        self.init(
            authRepository: authRepository,
            familyRepository: familyRepository,
            userRepository: userRepository,
            previewViewModel: nil
        )
    }

    init(
        authRepository: AuthRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        previewViewModel: SettingViewModel?
    ) {
        self.authRepository = authRepository
        self.familyRepository = familyRepository
        self.userRepository = userRepository
        self._viewModel = State(initialValue: previewViewModel)
    }

    var body: some View {
        NavigationStack {
            settingsContent
        }
    }

}

private extension SettingView {
    private var settingsContent: some View {
        settingsList
            .navigationTitle(AppStrings.localized("settings.title", defaultValue: "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .task { configureViewModelIfNeeded() }
            .modifier(InvitePresentationModifier(viewModel: $viewModel))
            .modifier(LogoutAlertModifier(viewModel: $viewModel))
            .modifier(
                BackupAndLifecycleAlertModifier(
                    showBackupAlert: $showBackupAlert,
                    lifecycleError: $lifecycleError
                )
            )
    }

    private func configureViewModelIfNeeded() {
        guard viewModel == nil else { return }
        let vm = SettingViewModel(
            authRepository: authRepository,
            userRepository: userRepository,
            familyRepository: familyRepository,
            appState: appState
        )
        viewModel = vm
    }

    private var settingsList: some View {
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

                    Text(AppStrings.localized("settings.premium_plan", defaultValue: "Premium Plan (Ad-Free)"))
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
                        Text(AppStrings.localized("settings.backup.title", defaultValue: "Backup"))
                            .font(.zenMaru(16, relativeTo: .body))
                            .foregroundColor(Color.onboardingHeadingText)
                        Spacer()
                    }
                    .frame(height: DSControlHeight.row)
                }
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
                } label: {
                    HStack(spacing: DSSpacing.gapMd) {
                        Image(systemName: "bell.badge")
                            .parentodoFont(16)
                            .foregroundColor(Color.onboardingHeadingText)
                        Text(
                            AppStrings.localized(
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
                            Text(AppStrings.localized("settings.logout.title", defaultValue: "Log Out"))
                                .font(.zenMaru(16, relativeTo: .body))
                                .foregroundColor(Color.onboardingError)
                            Spacer()
                        }
                        .frame(height: DSControlHeight.row)
                    }
                    .disabled(vm.isLoggingOut)
                }
            )
        }
    }

    private func memberLifecycleActionTitle(_ member: FamilyMemberInfo) -> String {
        member.isParent && member.userId == appState.currentUserUID
            ? AppStrings.localized("settings.member.leave", defaultValue: "Leave")
            : AppStrings.localized("settings.member.archive", defaultValue: "Archive")
    }

    private func periodBinding(for category: TimeCategory) -> Binding<Bool> {
        Binding(
            get: { !store.hiddenHomeCategories.contains(category) },
            set: { isOn in
                if isOn {
                    store.hiddenHomeCategories.remove(category)
                } else {
                    store.hiddenHomeCategories.insert(category)
                }
            }
        )
    }
}

private extension SettingView {

    private func archiveMember(_ member: FamilyMemberInfo) async {
        guard let uid = appState.currentUserUID else { return }
        do {
            try await store.archiveMember(memberId: member.id, by: uid, reason: "memberArchived")
        } catch {
            lifecycleError = AppStrings.localized(
                "settings.member.archive_failed",
                defaultValue: "Failed to archive member."
            )
            CrashLogger.recordError(error, context: ["action": "archiveMember"])
        }
    }

    private func restoreMember(_ member: FamilyMemberInfo) async {
        do {
            try await store.restoreMember(memberId: member.id, restoreTodos: true)
        } catch {
            lifecycleError = AppStrings.localized(
                "settings.member.restore_failed",
                defaultValue: "Failed to restore member."
            )
            CrashLogger.recordError(error, context: ["action": "restoreMember"])
        }
    }

    private func unsubscribeGuide(_ record: GuideRecord) async {
        do {
            try await store.unsubscribeGuide(record)
        } catch {
            lifecycleError = AppStrings.localized(
                "settings.guide.remove_failed",
                defaultValue: "Failed to remove guide."
            )
            CrashLogger.recordError(error, context: ["action": "unsubscribeGuide"])
        }
    }

    private func approveGuideUpgrade(_ record: GuideRecord) async {
        do {
            try await store.approveGuideUpgrade(record)
        } catch {
            lifecycleError = AppStrings.localized(
                "settings.guide.upgrade_failed",
                defaultValue: "Failed to approve guide upgrade."
            )
            CrashLogger.recordError(error, context: ["action": "approveGuideUpgrade"])
        }
    }

}

// MARK: - Share Sheet

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
