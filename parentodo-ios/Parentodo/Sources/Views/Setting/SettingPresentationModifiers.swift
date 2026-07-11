import SwiftUI

struct InvitePresentationModifier: ViewModifier {
    @Binding var viewModel: SettingViewModel?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: inviteURLPresentedBinding) {
                if let url = viewModel?.inviteURL {
                    ShareSheet(items: [inviteShareMessage(url)])
                }
            }
            .alert(AppStrings.localized("app.alert.error", defaultValue: "Error"), isPresented: inviteErrorBinding) {
                Button(AppStrings.localized("app.action.ok", defaultValue: "OK")) {
                    viewModel?.inviteError = nil
                }
            } message: {
                Text(viewModel?.inviteError ?? "")
            }
    }

    private var inviteURLPresentedBinding: Binding<Bool> {
        Binding(
            get: { viewModel?.inviteURL != nil },
            set: { if !$0 { viewModel?.inviteURL = nil } }
        )
    }

    private var inviteErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel?.inviteError != nil },
            set: { if !$0 { viewModel?.inviteError = nil } }
        )
    }

    private func inviteShareMessage(_ inviteURL: String) -> String {
        String(
            format: AppStrings.localized(
                "settings.invite.share_message",
                defaultValue: "Join my family on Parentodo! %@"
            ),
            inviteURL
        )
    }
}

struct BackupAndLifecycleAlertModifier: ViewModifier {
    @Binding var showBackupAlert: Bool
    @Binding var lifecycleError: String?

    func body(content: Content) -> some View {
        content
            .alert(
                AppStrings.localized("settings.backup.title", defaultValue: "Backup"),
                isPresented: $showBackupAlert
            ) {
                Button(AppStrings.localized("app.action.ok", defaultValue: "OK")) {}
            } message: {
                Text(
                    AppStrings.localized(
                        "settings.backup.unavailable",
                        defaultValue: "Backup not available in demo version"
                    )
                )
            }
            .alert(
                AppStrings.localized("settings.lifecycle.error", defaultValue: "Lifecycle Error"),
                isPresented: lifecycleErrorBinding
            ) {
                Button(AppStrings.localized("app.action.ok", defaultValue: "OK")) {
                    lifecycleError = nil
                }
            } message: {
                Text(lifecycleError ?? "")
            }
    }

    private var lifecycleErrorBinding: Binding<Bool> {
        Binding(
            get: { lifecycleError != nil },
            set: { if !$0 { lifecycleError = nil } }
        )
    }
}

struct LogoutAlertModifier: ViewModifier {
    @Binding var viewModel: SettingViewModel?

    func body(content: Content) -> some View {
        content
            .alert(
                viewModel?.confirmationTitle ?? AppStrings.localized(
                    "settings.logout.title",
                    defaultValue: "Log Out"
                ),
                isPresented: logoutConfirmationBinding
            ) {
                Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {}
                Button(viewModel?.confirmationTitle ?? "", role: .destructive) {
                    Task {
                        if viewModel?.confirmationAction == .leaveFamily {
                            await viewModel?.performLeave()
                        } else {
                            await viewModel?.performLogout()
                        }
                    }
                }
            } message: {
                Text(viewModel?.confirmationMessage ?? "")
            }
            .alert(
                AppStrings.localized("app.alert.error", defaultValue: "Error"),
                isPresented: logoutErrorBinding
            ) {
                Button(AppStrings.localized("app.action.ok", defaultValue: "OK")) {
                    viewModel?.logoutError = nil
                }
            } message: {
                Text(viewModel?.logoutError ?? "")
            }
            .alert(
                AppStrings.localized("app.alert.error", defaultValue: "Error"),
                isPresented: pendingSummaryErrorBinding
            ) {
                Button(AppStrings.localized("app.action.ok", defaultValue: "OK")) {
                    viewModel?.pendingSummaryError = nil
                }
            } message: {
                Text(viewModel?.pendingSummaryError ?? "")
            }
    }

    private var logoutConfirmationBinding: Binding<Bool> {
        Binding(
            get: { viewModel?.showLogoutConfirmation ?? false },
            set: { viewModel?.showLogoutConfirmation = $0 }
        )
    }

    private var logoutErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel?.logoutError != nil },
            set: { if !$0 { viewModel?.logoutError = nil } }
        )
    }
    private var pendingSummaryErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel?.pendingSummaryError != nil },
            set: { if !$0 { viewModel?.pendingSummaryError = nil } }
        )
    }
}
