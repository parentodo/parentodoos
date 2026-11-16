import SwiftUI

// MARK: - Field chrome

/// D-23 keeps the login rows white on the cream sheet with a 1pt outline, so they do not use
/// `DSTextField`'s unfilled felt row. Placeholder and input inks follow §6.16.
private struct LoginFieldChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .dsText(.body, ink: .input)
            .tint(DSColor.fillPrimary)
            .padding(.horizontal, DSSpacing.componentPaddingXMd)
            .padding(.vertical, DSSpacing.componentPaddingYMd)
            .frame(minHeight: DSControlHeight.field)
            .background(DSColor.surfacePage, in: RoundedRectangle(cornerRadius: DSRadius.thumbL))
            .overlay {
                RoundedRectangle(cornerRadius: DSRadius.thumbL)
                    .strokeBorder(DSColor.strokeControl, lineWidth: DSLineWidth.divider)
                    .allowsHitTesting(false)
            }
    }
}

private func loginPrompt(_ placeholder: String) -> Text {
    Text(placeholder).foregroundStyle(DSInk.secondary.color)
}

struct LoginEmailField: View {
    let placeholder: String
    let identifier: String
    @Binding var text: String

    var body: some View {
        TextField("", text: $text, prompt: loginPrompt(placeholder))
            .textContentType(.emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .modifier(LoginFieldChrome())
            .accessibilityLabel(placeholder)
            .accessibilityIdentifier(identifier)
    }
}

struct LoginSecureField: View {
    let placeholder: String
    let identifier: String
    @Binding var text: String

    var body: some View {
        SecureField("", text: $text, prompt: loginPrompt(placeholder))
            .textContentType(.password)
            .modifier(LoginFieldChrome())
            .accessibilityLabel(placeholder)
            .accessibilityIdentifier(identifier)
    }
}

// MARK: - Buttons

struct LoginPrimaryButton: View {
    let title: String
    let identifier: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        DSButton(title, width: .fill, accessibilityIdentifier: identifier, action: action)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .disabled(!isEnabled)
    }
}

struct LoginTextButton: View {
    let title: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        DSButton(
            title, variant: .greyText, size: .small, width: .fill,
            accessibilityIdentifier: identifier, action: action
        )
    }
}

// MARK: - Email Idle State (enter email + send link)

struct EmailIdleView: View {
    @Binding var emailText: String
    let isLoading: Bool
    let onSend: () -> Void

    var body: some View {
        VStack(spacing: DSSpacing.space12) {
            LoginEmailField(
                placeholder: AppStrings.auth("auth.email.field.placeholder", defaultValue: "Email"),
                identifier: "login-email-field",
                text: $emailText
            )

            LoginPrimaryButton(
                title: AppStrings.auth("auth.email.send_link", defaultValue: "Send sign-in link"),
                identifier: "login-send-link-button",
                isEnabled: !isLoading && !emailText.isEmpty,
                action: onSend
            )
        }
    }
}

// MARK: - Email Waiting State (link sent, resend/fallback)

struct EmailWaitingView: View {
    @Bindable var viewModel: LoginViewModel
    @Binding var passwordText: String
    let onResetEmail: () -> Void

    var body: some View {
        VStack(spacing: DSSpacing.space16) {
            VStack(spacing: DSSpacing.space8) {
                Image(systemName: "envelope.badge")
                    .symbolFont(40)
                    .foregroundStyle(DSColor.inkHeading)
                    .accessibilityHidden(true)

                Text(AppStrings.auth("auth.email.check", defaultValue: "Check your email"))
                    .dsText(.titleSection, ink: .heading)
                    .multilineTextAlignment(.center)

                Text(
                    String(
                        format: AppStrings.auth("auth.email.link_sent", defaultValue: "A link was sent to %@"),
                        viewModel.pendingEmail
                    )
                )
                .dsText(.bodySmall, ink: .body)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)

            LoginPrimaryButton(
                title: AppStrings.auth("auth.email.resend", defaultValue: "Resend"),
                identifier: "login-resend-button",
                isEnabled: !viewModel.resendCooldownActive && !viewModel.isLoading,
                action: { Task { await viewModel.resendMagicLink() } }
            )

            LoginTextButton(
                title: AppStrings.auth("auth.email.change", defaultValue: "Change email address"),
                identifier: "login-change-email-button",
                action: onResetEmail
            )

            LoginTextButton(
                title: AppStrings.auth("auth.password.sign_in", defaultValue: "Sign in with password"),
                identifier: "login-password-fallback-button",
                action: { viewModel.showPasswordFallback() }
            )

            if viewModel.emailFlowState == .passwordFallback {
                PasswordFallbackView(
                    viewModel: viewModel,
                    passwordText: $passwordText
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }
}

// MARK: - Password Fallback Section

struct PasswordFallbackView: View {
    @Bindable var viewModel: LoginViewModel
    @Binding var passwordText: String
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: DSSpacing.space12) {
            LoginSecureField(
                placeholder: AppStrings.auth("auth.password.field.placeholder", defaultValue: "Password"),
                identifier: "login-password-field",
                text: $passwordText
            )

            LoginPrimaryButton(
                title: AppStrings.auth("auth.password.continue", defaultValue: "Continue"),
                identifier: "login-password-continue-button",
                isEnabled: !viewModel.isLoading && !passwordText.isEmpty
            ) {
                Task {
                    await viewModel.passwordFallbackSignIn(
                        email: viewModel.pendingEmail,
                        password: passwordText
                    )
                    if viewModel.isAuthenticated {
                        appState.currentUserUID = viewModel.authResult?.uid
                        await viewModel.onLogin(appState: appState)
                    }
                }
            }

            LoginTextButton(
                title: AppStrings.auth("auth.password.back_to_link", defaultValue: "Back to link"),
                identifier: "login-back-to-link-button",
                action: { viewModel.hidePasswordFallback() }
            )
        }
    }
}
