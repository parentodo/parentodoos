import SwiftUI

private enum DialogMetrics {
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

struct SettingDialogAction {
    enum Style { case primary, secondary, destructive }

    let title: String
    var style: Style = .primary
    let handler: () -> Void
}

struct SettingDialogView: View {
    let title: String
    let message: String
    let actions: [SettingDialogAction]

    var body: some View {
        ZStack {
            Color.black.opacity(DialogMetrics.backdropOpacity)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            card
        }
    }

    private var card: some View {
        VStack(spacing: DialogMetrics.blockSpacing) {
            VStack(spacing: DialogMetrics.titleBodyGap) {
                Text(title)
                    .font(DSFont.headingSm.swiftUIFont)
                    .foregroundColor(.onboardingBodyText)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(DSFont.bodyMd.swiftUIFont)
                    .foregroundColor(.onboardingBodyText)
                    .multilineTextAlignment(.center)
            }
            actionButtons
        }
        .padding(.vertical, DialogMetrics.blockSpacing)
        .padding(.horizontal, DialogMetrics.horizontalInset)
        .frame(width: DialogMetrics.surfaceWidth)
        .background(
            RoundedRectangle(cornerRadius: DialogMetrics.surfaceCornerRadius, style: .continuous)
                .fill(Color.onboardingSurface)
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder
    private var actionButtons: some View {
        if actions.count == 2, !actions.contains(where: { $0.style == .destructive }) {
            HStack(spacing: DialogMetrics.buttonGap) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    dialogButton(action)
                        .frame(maxWidth: .infinity)
                        .frame(minWidth: DialogMetrics.buttonMinWidth)
                }
            }
        } else {
            VStack(spacing: DialogMetrics.buttonGap) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    dialogButton(action)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func dialogButton(_ action: SettingDialogAction) -> some View {
        Button(action: action.handler) {
            Text(action.title)
                .font(DSFont.labelMd.swiftUIFont)
                .frame(maxWidth: .infinity)
                .frame(minHeight: DialogMetrics.buttonHeight)
        }
        .buttonStyle(DialogButtonStyle(style: action.style))
        .accessibilityLabel(action.title)
    }
}

private struct DialogButtonStyle: ButtonStyle {
    let style: SettingDialogAction.Style

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(labelColor)
            .background(
                RoundedRectangle(cornerRadius: DialogMetrics.buttonCornerRadius, style: .continuous)
                    .fill(backgroundColor)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: DialogMetrics.buttonCornerRadius, style: .continuous))
    }

    private var backgroundColor: Color {
        .onboardingFillMuted
    }

    private var labelColor: Color {
        switch style {
        case .primary: return .onboardingPrimaryActionForeground
        case .secondary: return .onboardingBodyText
        case .destructive: return .onboardingError
        }
    }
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
                        AppStrings.localized("app.alert.error", defaultValue: "Error")
                    },
                    message: { viewModel?.inviteError ?? "" },
                    actions: {
                        [
                            SettingDialogAction(
                                title: AppStrings.localized("app.action.ok", defaultValue: "OK")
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
            .modifier(
                SettingDialogPresenter(
                    isPresented: $showBackupAlert,
                    title: {
                        AppStrings.localized("settings.backup.title", defaultValue: "Backup")
                    },
                    message: {
                        AppStrings.localized(
                            "settings.backup.unavailable",
                            defaultValue: "Backup not available in demo version"
                        )
                    },
                    actions: {
                        [
                            SettingDialogAction(
                                title: AppStrings.localized("app.action.ok", defaultValue: "OK")
                            ) {
                                showBackupAlert = false
                            }
                        ]
                    }
                )
            )
            .modifier(
                SettingDialogPresenter(
                    isPresented: lifecycleErrorBinding,
                    title: {
                        AppStrings.localized("settings.lifecycle.error", defaultValue: "Lifecycle Error")
                    },
                    message: { lifecycleError ?? "" },
                    actions: {
                        [
                            SettingDialogAction(
                                title: AppStrings.localized("app.action.ok", defaultValue: "OK")
                            ) {
                                lifecycleError = nil
                            }
                        ]
                    }
                )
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
                        viewModel?.confirmationTitle ?? AppStrings.localized(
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
                        AppStrings.localized("app.alert.error", defaultValue: "Error")
                    },
                    message: { viewModel?.logoutError ?? "" },
                    actions: {
                        [
                            SettingDialogAction(
                                title: AppStrings.localized("app.action.ok", defaultValue: "OK")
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
                title: AppStrings.localized("app.action.cancel", defaultValue: "Cancel"),
                style: .secondary
            ) {
                viewModel?.showLogoutConfirmation = false
            },
            SettingDialogAction(
                title: viewModel?.confirmationTitle ?? "",
                style: .destructive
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
