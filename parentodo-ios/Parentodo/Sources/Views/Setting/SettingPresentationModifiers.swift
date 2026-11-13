import SwiftUI

enum DialogMetrics {
    // 290 - 2x24 = 109 + 24 gap + 109: the inset is fixed by the frame's
    // 109x52 side-by-side buttons, do not raise it to the 32 block spacing.
    static let surfaceWidth: CGFloat = 290
    static let surfaceCornerRadius = DSRadius.surfaceXl
    static let blockSpacing: CGFloat = 32
    static let horizontalInset = DSSpacing.screenMarginLg
    static let buttonGap = DSSpacing.gapXl
    static let buttonHeight = DSControlHeight.field
    static let buttonCornerRadius = DSRadius.capsule
    static let buttonMinWidth: CGFloat = 109
    static let titleBodyGap = DSSpacing.gapMd
    static let backdropOpacity = 0.4
}

struct SettingDialogPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let title: () -> String
    let message: () -> String
    let actions: () -> [SettingDialogAction]

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPresented {
                    SettingDialogView(
                        title: title(),
                        message: message(),
                        actions: actions()
                    )
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: isPresented)
    }
}

struct InvitePresentationModifier: ViewModifier {
    @Binding var viewModel: SettingViewModel?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: inviteURLPresentedBinding) {
                if let url = viewModel?.inviteURL {
                    ShareSheet(items: [inviteShareMessage(url)]).blocksNotificationDelivery()
                }
            }
            .modifier(
                SettingDialogPresenter(
                    isPresented: inviteErrorBinding,
                    title: {
                        AppStrings.common("app.alert.error", defaultValue: "Error")
                    },
                    message: { viewModel?.inviteError ?? "" },
                    actions: {
                        [
                            SettingDialogAction(
                                title: AppStrings.common("app.action.ok", defaultValue: "OK"),
                                accessibilityIdentifier: "setting-dialog-invite-error-ok"
                            ) {
                                viewModel?.inviteError = nil
                            }
                        ]
                    }
                )
            )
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
            format: AppStrings.settings(
                "settings.invite.share_message",
                defaultValue: "Join my family on ParenTodo! %@"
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
            .modifier(backupDialog)
            .modifier(lifecycleDialog)
    }

    private var backupDialog: SettingDialogPresenter {
        SettingDialogPresenter(
            isPresented: $showBackupAlert,
            title: {
                AppStrings.settings("settings.backup.title", defaultValue: "Backup")
            },
            message: {
                AppStrings.settings("settings.backup.unavailable", defaultValue: "Backup not available in demo version")
            },
            actions: {
                [
                    SettingDialogAction(
                        title: AppStrings.common("app.action.ok", defaultValue: "OK"),
                        accessibilityIdentifier: "setting-dialog-backup-ok"
                    ) {
                        showBackupAlert = false
                    }
                ]
            }
        )
    }

    private var lifecycleDialog: SettingDialogPresenter {
        SettingDialogPresenter(
            isPresented: lifecycleErrorBinding,
            title: {
                AppStrings.settings("settings.lifecycle.error", defaultValue: "Lifecycle Error")
            },
            message: { lifecycleError ?? "" },
            actions: {
                [
                    SettingDialogAction(
                        title: AppStrings.common("app.action.ok", defaultValue: "OK"),
                        accessibilityIdentifier: "setting-dialog-lifecycle-error-ok"
                    ) {
                        lifecycleError = nil
                    }
                ]
            }
        )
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
            .modifier(
                SettingDialogPresenter(
                    isPresented: logoutConfirmationBinding,
                    title: {
                        viewModel?.confirmationTitle ?? AppStrings.settings(
                            "settings.logout.title",
                            defaultValue: "Log Out"
                        )
                    },
                    message: { viewModel?.confirmationMessage ?? "" },
                    actions: { confirmationActions() }
                )
            )
            .modifier(
                SettingDialogPresenter(
                    isPresented: logoutErrorBinding,
                    title: {
                        AppStrings.common("app.alert.error", defaultValue: "Error")
                    },
                    message: { viewModel?.logoutError ?? "" },
                    actions: {
                        [
                            SettingDialogAction(
                                title: AppStrings.common("app.action.ok", defaultValue: "OK"),
                                accessibilityIdentifier: "setting-dialog-logout-error-ok"
                            ) {
                                viewModel?.logoutError = nil
                            }
                        ]
                    }
                )
            )
    }

    private func confirmationActions() -> [SettingDialogAction] {
        [
            SettingDialogAction(
                title: AppStrings.common("app.action.cancel", defaultValue: "Cancel"),
                style: .secondary,
                accessibilityIdentifier: "setting-dialog-logout-cancel"
            ) {
                viewModel?.showLogoutConfirmation = false
            },
            SettingDialogAction(
                title: viewModel?.confirmationTitle ?? "",
                style: .destructive,
                accessibilityIdentifier: "setting-dialog-logout-confirm"
            ) {
                viewModel?.showLogoutConfirmation = false
                Task {
                    if viewModel?.confirmationAction == .leaveFamily {
                        await viewModel?.performLeave()
                    } else {
                        await viewModel?.performLogout()
                    }
                }
            }
        ]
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
