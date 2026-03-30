import SwiftUI

struct SettingView: View {
    @Environment(AppState.self) private var appState
    let authRepository: AuthRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let userRepository: UserRepositoryProtocol

    @State private var viewModel: SettingViewModel?
    @State private var showAddMember = false
    @State private var isCreatingInvite = false
    @State private var inviteURL: String?
    @State private var inviteError: String?
    @State private var enabledCategories: Set<TimeCategory> = Set(TimeCategory.allCases)
    @State private var showBackupAlert = false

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
            List {
                // Family members (Figma: children first, "編集" buttons, "+" in header, no role subtitle)
                Section {
                    ForEach(HardcodedData.familyMembers) { member in
                        HStack(spacing: 12) {
                            AvatarImageView(style: member.avatarStyle, size: 40)

                            Text(member.name)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.parentodoText)

                            Spacer()

                            Button("Edit") {}
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.parentodoPinkDark)
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    HStack {
                        Text("Family")
                        Spacer()
                        Button {
                            createAndShareInvite()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.parentodoPinkDark)
                        }
                        .disabled(isCreatingInvite)
                    }
                }

                // Active todo sets only (Figma shows 3: 出産準備, 出産後のうつ管理, 予防接種)
                Section("Active Todo Sets") {
                    ForEach(HardcodedData.activeTodoSets) { todoSet in
                        HStack(spacing: 12) {
                            TodoSetImageView(todoSet: todoSet, size: 32)

                            Text(todoSet.title)
                                .font(.system(size: 16))
                                .foregroundColor(.parentodoText)

                            Spacer()

                            Text("Details")
                                .font(.system(size: 14))
                                .foregroundColor(.parentodoPinkDark)
                        }
                    }
                }

                // Period display toggles (Figma: 9 categories inline)
                Section("Period Display") {
                    ForEach(TimeCategory.allCases) { category in
                        Toggle(category.displayName, isOn: Binding(
                            get: { enabledCategories.contains(category) },
                            set: { isOn in
                                if isOn {
                                    enabledCategories.insert(category)
                                } else {
                                    enabledCategories.remove(category)
                                }
                            }
                        ))
                        .tint(.parentodoPinkDark)
                    }
                }

                // Premium plan banner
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

                // Backup button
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

                // Logout button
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
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if viewModel == nil {
                    viewModel = SettingViewModel(
                        authRepository: authRepository,
                        appState: appState
                    )
                }
            }
            .sheet(isPresented: Binding(
                get: { inviteURL != nil },
                set: { if !$0 { inviteURL = nil } }
            )) {
                if let url = inviteURL {
                    ShareSheet(items: ["Join my family on Parentodo! \(url)"])
                }
            }
            .alert("Error", isPresented: Binding(
                get: { inviteError != nil },
                set: { if !$0 { inviteError = nil } }
            )) {
                Button("OK") { inviteError = nil }
            } message: {
                Text(inviteError ?? "")
            }
            .alert("Backup", isPresented: $showBackupAlert) {
                Button("OK") {}
            } message: {
                Text("Backup not available in demo version")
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

    private func createAndShareInvite() {
        guard !isCreatingInvite, let uid = appState.currentUserUID else { return }
        isCreatingInvite = true
        Task {
            do {
                guard let familyId = try await userRepository.fetchFamilyId(uid: uid) else {
                    inviteError = "No family found. Complete onboarding first."
                    isCreatingInvite = false
                    return
                }
                let result = try await familyRepository.createInvite(
                    familyId: familyId,
                    userId: uid
                )
                let base = ParentodoApp.inviteBaseURL + ParentodoApp.invitePath
                inviteURL = "\(base)\(result.token)?c=\(result.shortCode)"
            } catch {
                inviteError = "Failed to create invite. Please try again."
                CrashLogger.recordError(error, context: ["action": "createInvite"])
            }
            isCreatingInvite = false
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
