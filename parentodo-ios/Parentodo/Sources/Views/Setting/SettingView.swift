import SwiftUI

struct SettingView: View {
    @Environment(AppState.self) private var appState
    @Environment(FamilyDataStore.self) private var store
    let authRepository: AuthRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol

    @State private var viewModel: SettingViewModel?
    @State private var enabledCategories: Set<TimeCategory> = Set(TimeCategory.allCases)
    @State private var showBackupAlert = false
    @State private var lifecycleError: String?

    init(
        authRepository: AuthRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        previewViewModel: SettingViewModel? = nil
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
        let presentedSettings = settingsList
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

        return presentedSettings
    }

    private func configureViewModelIfNeeded() {
        guard viewModel == nil else { return }
        let vm = SettingViewModel(
            authRepository: authRepository,
            userRepository: userRepository,
            familyRepository: familyRepository,
            todoRepository: store.todoRepo,
            appState: appState
        )
        viewModel = vm
    }

    private var settingsList: some View {
        List {
            familySection
            activeGuidesSection
            periodDisplaySection
            premiumPlanSection
            backupSection
            debugSection
            logoutSection
        }
    }

    private var familySection: some View {
        Section {
            ForEach(store.members) { member in
                familyMemberRow(member)
            }
        } header: {
            HStack {
                Text(AppStrings.localized("settings.family.title", defaultValue: "Family"))
                Spacer()
                inviteButton
            }
        }
    }

    private func familyMemberRow(_ member: FamilyMemberInfo) -> some View {
        HStack(spacing: 12) {
            AvatarImageView(style: member.avatarStyle, size: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(member.name)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.parentodoText)
                if member.isArchived {
                    Text(AppStrings.localized("settings.member.archived", defaultValue: "Archived"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()
            memberLifecycleButton(member)
        }
        .padding(.vertical, 4)
    }

    private var inviteButton: some View {
        Button {
            viewModel?.createAndShareInvite()
        } label: {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 22))
                .foregroundColor(.parentodoPinkDark)
        }
        .disabled(viewModel?.isCreatingInvite ?? true)
        .accessibilityLabel(
            AppStrings.localized(
                "settings.invite.accessibility_label",
                defaultValue: "Invite a family member"
            )
        )
    }

    @ViewBuilder
    private func memberLifecycleButton(_ member: FamilyMemberInfo) -> some View {
        if member.isArchived {
            Button(AppStrings.localized("settings.member.restore", defaultValue: "Restore")) {
                Task { await restoreMember(member) }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.parentodoPinkDark)
        } else {
            Button(memberLifecycleActionTitle(member)) {
                if member.isParent && member.userId == appState.currentUserUID {
                    Task { await viewModel?.requestLeaveConfirmation(memberID: member.id) }
                } else {
                    Task { await archiveMember(member) }
                }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.parentodoPinkDark)
        }
    }

    private var activeGuidesSection: some View {
        Section(AppStrings.localized("settings.active_guides.title", defaultValue: "Active Guides")) {
            ForEach(activeGuideRows) { row in
                activeGuideRow(row)
            }
        }
    }

    private var activeGuideRows: [SettingViewModel.GuidePresentationRow] {
        viewModel?.guidePresentationRows(
            records: store.activeGuides,
            availableGuides: store.availableGuides,
            membersById: store.membersById
        ) ?? []
    }

    private func activeGuideRow(_ row: SettingViewModel.GuidePresentationRow) -> some View {
        HStack(spacing: 12) {
            Text(row.icon)
                .font(.system(size: 20))
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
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
                    Task { await approveGuideUpgrade(row.record) }
                }
                .font(.system(size: 14))
                .foregroundColor(.parentodoPinkDark)
            }

            Button(AppStrings.localized("settings.guide.remove", defaultValue: "Remove"), role: .destructive) {
                Task { await unsubscribeGuide(row.record) }
            }
            .font(.system(size: 14))
        }
    }

    private var periodDisplaySection: some View {
        Section(AppStrings.localized("settings.period_display.title", defaultValue: "Period Display")) {
            ForEach(TimeCategory.allCases) { category in
                Toggle(category.displayName, isOn: periodBinding(for: category))
                    .tint(.parentodoPinkDark)
            }
        }
    }

    private var premiumPlanSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "star.fill")
                    .font(.system(size: 20))
                    .foregroundColor(.yellow)

                Text(AppStrings.localized("settings.premium_plan", defaultValue: "Premium Plan (Ad-Free)"))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.parentodoText)

                Spacer()
            }
            .padding(.vertical, 4)
        }
    }

    private var backupSection: some View {
        Section {
            Button {
                showBackupAlert = true
            } label: {
                HStack {
                    Text(AppStrings.localized("settings.backup.title", defaultValue: "Backup"))
                        .foregroundColor(.parentodoText)
                    Spacer()
                }
            }
        }
    }

    @ViewBuilder
    private var debugSection: some View {
        #if DEBUG
        Section(AppStrings.localized("settings.debug.title", defaultValue: "Debug")) {
            NavigationLink {
                DebugNotificationsView()
            } label: {
                HStack {
                    Image(systemName: "bell.badge")
                    Text(
                        AppStrings.localized(
                            "settings.debug.scheduled_notifications",
                            defaultValue: "Scheduled Notifications"
                        )
                    )
                }
            }
            .accessibilityIdentifier("debug-scheduled-notifications")
        }
        #endif
    }

    @ViewBuilder
    private var logoutSection: some View {
        if let vm = viewModel {
            Section {
                Button(role: .destructive) {
                    Task { await vm.requestLogoutConfirmation() }
                } label: {
                    HStack {
                        Text(AppStrings.localized("settings.logout.title", defaultValue: "Log Out"))
                        Spacer()
                    }
                }
                .disabled(vm.isLoggingOut)
            }
        }
    }

    private func memberLifecycleActionTitle(_ member: FamilyMemberInfo) -> String {
        member.isParent && member.userId == appState.currentUserUID
            ? AppStrings.localized("settings.member.leave", defaultValue: "Leave")
            : AppStrings.localized("settings.member.archive", defaultValue: "Archive")
    }

    private func periodBinding(for category: TimeCategory) -> Binding<Bool> {
        Binding(
            get: { enabledCategories.contains(category) },
            set: { isOn in
                if isOn {
                    enabledCategories.insert(category)
                } else {
                    enabledCategories.remove(category)
                }
            }
        )
    }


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
