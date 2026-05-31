import SwiftUI

struct SettingView: View {
    @Environment(AppState.self) private var appState
    @Environment(FamilyDataStore.self) private var store
    let authRepository: AuthRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol

    @State private var viewModel: SettingViewModel?
    @State private var showAddMember = false
    @State private var enabledCategories: Set<TimeCategory> = Set(TimeCategory.allCases)
    @State private var showBackupAlert = false
    @State private var lifecycleError: String?
    @State private var showFamilyDeletionConfirmation = false
    @State private var familyDeletionName = ""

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
            settingsList
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if viewModel == nil {
                    let vm = SettingViewModel(
                        authRepository: authRepository,
                        appState: appState
                    )
                    vm.configureInvite(
                        userRepository: userRepository,
                        familyRepository: familyRepository
                    )
                    viewModel = vm
                }
            }
            .sheet(isPresented: Binding(
                get: { viewModel?.inviteURL != nil },
                set: { if !$0 { viewModel?.inviteURL = nil } }
            )) {
                if let url = viewModel?.inviteURL {
                    ShareSheet(items: ["Join my family on Parentodo! \(url)"])
                }
            }
            .alert("Error", isPresented: Binding(
                get: { viewModel?.inviteError != nil },
                set: { if !$0 { viewModel?.inviteError = nil } }
            )) {
                Button("OK") { viewModel?.inviteError = nil }
            } message: {
                Text(viewModel?.inviteError ?? "")
            }
            .alert("Backup", isPresented: $showBackupAlert) {
                Button("OK") {}
            } message: {
                Text("Backup not available in demo version")
            }
            .alert("Lifecycle Error", isPresented: Binding(
                get: { lifecycleError != nil },
                set: { if !$0 { lifecycleError = nil } }
            )) {
                Button("OK") { lifecycleError = nil }
            } message: {
                Text(lifecycleError ?? "")
            }
            .alert("Request family deletion", isPresented: $showFamilyDeletionConfirmation) {
                TextField("Type family name", text: $familyDeletionName)
                Button("Cancel", role: .cancel) { familyDeletionName = "" }
                Button("Request deletion", role: .destructive) {
                    Task { await requestFamilyDeletion() }
                }
            } message: {
                Text("This marks the family for pending deletion. Type the family name or confirmation label to continue.")
            }
            .alert(
                "Log Out",
                isPresented: Binding(
                    get: { viewModel?.showLogoutConfirmation ?? false },
                    set: { viewModel?.showLogoutConfirmation = $0 }
                )
            ) {
                Button("Cancel", role: .cancel) {}
                Button("Log Out", role: .destructive) {
                    Task { await viewModel?.performLogout() }
                }
            } message: {
                Text("Are you sure you want to log out?")
            }
            .alert(
                "Error",
                isPresented: Binding(
                    get: { viewModel?.logoutError != nil },
                    set: { if !$0 { viewModel?.logoutError = nil } }
                )
            ) {
                Button("OK") { viewModel?.logoutError = nil }
            } message: {
                Text(viewModel?.logoutError ?? "")
            }
        }
    }

}

private extension SettingView {
    private var settingsList: some View {
        List {
            familySection
            activeGuidesSection
            periodDisplaySection
            premiumPlanSection
            backupSection
            familyDeletionSection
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
                Text("Family")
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
                    Text("Archived")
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
    }

    @ViewBuilder
    private func memberLifecycleButton(_ member: FamilyMemberInfo) -> some View {
        if member.isArchived {
            Button("Restore") {
                Task { await restoreMember(member) }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.parentodoPinkDark)
        } else {
            Button(memberLifecycleActionTitle(member)) {
                Task { await archiveMember(member) }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.parentodoPinkDark)
        }
    }

    private var activeGuidesSection: some View {
        Section("Active Guides") {
            ForEach(store.activeGuides.filter { $0.unsubscribedAt == nil }) { record in
                activeGuideRow(record)
            }
        }
    }

    private func activeGuideRow(_ record: GuideRecord) -> some View {
        let guide = store.availableGuides.first { $0.id == record.sourceGuideId }
        return HStack(spacing: 12) {
            Text(guide?.icon ?? "📌")
                .font(.system(size: 20))
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(guide?.title ?? record.sourceGuideId)
                    .font(.system(size: 16))
                    .foregroundColor(.parentodoText)
                Text(guideSubjectSummary(record))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if record.pendingUpgradeTo != nil {
                Button("Upgrade") {
                    Task { await approveGuideUpgrade(record) }
                }
                .font(.system(size: 14))
                .foregroundColor(.parentodoPinkDark)
            }

            Button("Remove", role: .destructive) {
                Task { await unsubscribeGuide(record) }
            }
            .font(.system(size: 14))
        }
    }

    private var periodDisplaySection: some View {
        Section("Period Display") {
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

                Text("Premium Plan (Ad-Free)")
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
                    Text("Backup")
                        .foregroundColor(.parentodoText)
                    Spacer()
                }
            }
        }
    }

    private var familyDeletionSection: some View {
        Section {
            Button("Request family deletion", role: .destructive) {
                showFamilyDeletionConfirmation = true
            }
        } header: {
            Text("Family deletion")
        } footer: {
            Text("Last-parent deletion enters pending deletion; hard-delete automation is tracked separately.")
        }
    }

    @ViewBuilder
    private var debugSection: some View {
        #if DEBUG
        Section("Debug") {
            NavigationLink {
                DebugNotificationsView()
            } label: {
                HStack {
                    Image(systemName: "bell.badge")
                    Text("Scheduled Notifications")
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
                    vm.showLogoutConfirmation = true
                } label: {
                    HStack {
                        Text("Log Out")
                        Spacer()
                    }
                }
                .disabled(vm.isLoggingOut)
            }
        }
    }

    private func memberLifecycleActionTitle(_ member: FamilyMemberInfo) -> String {
        member.isParent && member.userId == appState.currentUserUID ? "Leave" : "Archive"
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

    private func guideSubjectSummary(_ record: GuideRecord) -> String {
        let names = record.guideSubscriptions.compactMap { subscription in
            subscription.subjectMemberId.flatMap { store.membersById[$0]?.name }
        }
        let subject = names.isEmpty ? "Family" : names.joined(separator: ", ")
        if let pending = record.pendingUpgradeTo {
            return "\(subject) · upgrade v\(pending) available"
        }
        return subject
    }

    private func archiveMember(_ member: FamilyMemberInfo) async {
        guard let uid = appState.currentUserUID else { return }
        do {
            let reason = member.isParent && member.userId == uid ? "selfLeft" : "memberArchived"
            try await store.archiveMember(memberId: member.id, by: uid, reason: reason)
        } catch {
            lifecycleError = "Failed to archive member."
            CrashLogger.recordError(error, context: ["action": "archiveMember"])
        }
    }

    private func restoreMember(_ member: FamilyMemberInfo) async {
        do {
            try await store.restoreMember(memberId: member.id, restoreTodos: true)
        } catch {
            lifecycleError = "Failed to restore member."
            CrashLogger.recordError(error, context: ["action": "restoreMember"])
        }
    }

    private func unsubscribeGuide(_ record: GuideRecord) async {
        do {
            try await store.unsubscribeGuide(record)
        } catch {
            lifecycleError = "Failed to remove guide."
            CrashLogger.recordError(error, context: ["action": "unsubscribeGuide"])
        }
    }

    private func approveGuideUpgrade(_ record: GuideRecord) async {
        do {
            try await store.approveGuideUpgrade(record)
        } catch {
            lifecycleError = "Failed to approve guide upgrade."
            CrashLogger.recordError(error, context: ["action": "approveGuideUpgrade"])
        }
    }

    private func requestFamilyDeletion() async {
        guard let uid = appState.currentUserUID else { return }
        do {
            try await store.requestFamilyDeletion(by: uid, confirmationName: familyDeletionName)
            familyDeletionName = ""
        } catch {
            lifecycleError = "Failed to request family deletion."
            CrashLogger.recordError(error, context: ["action": "requestFamilyDeletion"])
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

// MARK: - Sort Settings

struct SortSettingsView: View {
    @State private var selectedSort = "By Time Category"
    private let sortOptions = ["By Time Category", "By Assignee", "By Label", "By Date Created"]

    var body: some View {
        List {
            ForEach(sortOptions, id: \.self) { option in
                HStack {
                    Text(option)
                    Spacer()
                    if option == selectedSort {
                        Image(systemName: "checkmark")
                            .foregroundColor(.parentodoPinkDark)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { selectedSort = option }
            }
        }
        .navigationTitle("Sort Order")
    }
}
