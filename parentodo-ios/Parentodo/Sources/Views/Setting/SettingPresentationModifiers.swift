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

struct FamilyDeletionAlertModifier: ViewModifier {
    @Binding var showFamilyDeletionConfirmation: Bool
    @Binding var familyDeletionName: String
    let requestFamilyDeletion: () -> Void

    func body(content: Content) -> some View {
        content
            .alert(
                AppStrings.localized("settings.family_deletion.request", defaultValue: "Request family deletion"),
                isPresented: $showFamilyDeletionConfirmation
            ) {
                TextField(
                    AppStrings.localized("settings.family_deletion.type_name", defaultValue: "Type family name"),
                    text: $familyDeletionName
                )
                Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                    familyDeletionName = ""
                }
                Button(
                    AppStrings.localized("settings.family_deletion.request_short", defaultValue: "Request deletion"),
                    role: .destructive,
                    action: requestFamilyDeletion
                )
            } message: {
                Text(
                    AppStrings.localized(
                        "settings.family_deletion.warning",
                        defaultValue: "This marks the family for pending deletion. "
                            + "Type the family name or confirmation label to continue."
                    )
                )
            }
    }
}

struct LogoutAlertModifier: ViewModifier {
    @Binding var viewModel: SettingViewModel?

    func body(content: Content) -> some View {
        content
            .alert(
                AppStrings.localized("settings.logout.title", defaultValue: "Log Out"),
                isPresented: logoutConfirmationBinding
            ) {
                Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {}
                Button(
                    AppStrings.localized("settings.logout.title", defaultValue: "Log Out"),
                    role: .destructive
                ) {
                    Task { await viewModel?.performLogout() }
                }
            } message: {
                Text(
                    AppStrings.localized(
                        "settings.logout.confirm_message",
                        defaultValue: "Are you sure you want to log out?"
                    )
                )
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
}
