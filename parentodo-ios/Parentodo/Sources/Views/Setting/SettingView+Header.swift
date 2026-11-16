import SwiftUI

extension SettingView {
    var settingsContent: some View {
        settingsList
            .navigationTitle(AppStrings.settings("settings.title", defaultValue: "Settings"))
            .toolbar(.hidden, for: .navigationBar)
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
}
