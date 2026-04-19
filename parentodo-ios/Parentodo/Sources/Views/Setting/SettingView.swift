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
                    ForEach(store.members) { member in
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
                            viewModel?.createAndShareInvite()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.parentodoPinkDark)
                        }
                        .disabled(viewModel?.isCreatingInvite ?? true)
                    }
                }

                // Active guides
                Section("Active Guides") {
                    ForEach(store.availableGuides) { guide in
                        HStack(spacing: 12) {
                            Text(guide.icon)
                                .font(.system(size: 20))
                                .frame(width: 32, height: 32)

                            Text(guide.title)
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

                // Debug notifications (Debug builds only)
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
