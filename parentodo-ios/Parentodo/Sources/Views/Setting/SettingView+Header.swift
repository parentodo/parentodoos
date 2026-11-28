import SwiftUI

extension SettingView {
    var settingsContent: some View {
        settingsList
            .navigationTitle(AppStrings.settings("settings.title", defaultValue: "Settings"))
            .toolbar(.hidden, for: .navigationBar)
            .task { configureViewModelIfNeeded() }
            .navigationDestination(isPresented: $showAccountDeletion) {
                if let accountDeletionViewModel {
                    AccountDeletionView(viewModel: accountDeletionViewModel)
                        .analyticsScreen(.pushAccountDeletion)
                }
            }
            .onChange(of: appState.accountDeletionReauthLink, initial: true) { _, link in
                if link != nil { showAccountDeletion = true }
            }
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
        if accountDeletionViewModel == nil {
            accountDeletionViewModel = AccountDeletionViewModel(
                service: AccountDeletionService(
                    authRepository: authRepository, userRepository: userRepository, session: session
                ),
                appState: appState
            )
        }
        guard viewModel == nil else { return }
        let vm = SettingViewModel(
            session: session,
            userRepository: userRepository,
            familyRepository: familyRepository,
            appState: appState
        )
        viewModel = vm
    }
}
