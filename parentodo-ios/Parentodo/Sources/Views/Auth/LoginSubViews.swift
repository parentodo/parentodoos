import SwiftUI

// MARK: - Field chrome

private struct LoginFieldChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.zenMaruRegular(16, relativeTo: .body))
            .foregroundStyle(Color.onboardingHeadingText)
            .padding(.horizontal, DSSpacing.componentPaddingXMd)
            .padding(.vertical, 14)
            .frame(minHeight: DSControlHeight.field)
            .background(Color.white, in: RoundedRectangle(cornerRadius: DSRadius.controlMd))
            .overlay {
                RoundedRectangle(cornerRadius: DSRadius.controlMd)
                    .strokeBorder(Color.onboardingBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

struct LoginEmailField: View {
    let placeholder: String
    let identifier: String
    @Binding var text: String

    var body: some View {
        TextField(placeholder, text: $text)
            .textContentType(.emailAddress)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .modifier(LoginFieldChrome())
            .accessibilityIdentifier(identifier)
    }
}

struct LoginSecureField: View {
    let placeholder: String
    let identifier: String
    @Binding var text: String

    var body: some View {
        SecureField(placeholder, text: $text)
            .textContentType(.password)
            .modifier(LoginFieldChrome())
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
        Button(action: action) {
            Text(title)
                .font(.zenMaruMedium(16, relativeTo: .headline))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(
                    isEnabled
                        ? Color.onboardingPrimaryActionForeground
                        : Color.onboardingPrimaryActionDisabledForeground
                )
                .padding(.horizontal, DSSpacing.componentPaddingXMd)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .frame(minHeight: DSControlHeight.field)
                .background(
                    isEnabled
                        ? Color.onboardingPrimaryActionBackground
                        : Color.onboardingBorder,
                    in: Capsule()
                )
        }
        .buttonStyle(LoginCapsuleButtonStyle())
        .disabled(!isEnabled)
        .accessibilityIdentifier(identifier)
    }
}

/// The plain button style dims disabled labels to about half opacity, which
/// drops the disabled ink below 3:1. This style keeps the token colour.
private struct LoginCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct LoginTextButton: View {
    let title: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.zenMaruMedium(14, relativeTo: .footnote))
                .foregroundStyle(Color.onboardingHeadingText)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Email Idle State (enter email + send link)

struct EmailIdleView: View {
    @Binding var emailText: String
    let isLoading: Bool
    let onSend: () -> Void

    var body: some View {
        VStack(spacing: DSSpacing.gapMd) {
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
        VStack(spacing: DSSpacing.gapLg) {
            VStack(spacing: DSSpacing.gapSm) {
                Image(systemName: "envelope.badge")
                    .parentodoFont(40)
                    .foregroundStyle(Color.onboardingHeadingText)
                    .accessibilityHidden(true)

                Text(AppStrings.auth("auth.email.check", defaultValue: "Check your email"))
                    .font(.zenMaru(20, relativeTo: .title3))
                    .foregroundStyle(Color.onboardingHeadingText)
                    .multilineTextAlignment(.center)

                Text(
                    String(
                        format: AppStrings.auth("auth.email.link_sent", defaultValue: "A link was sent to %@"),
                        viewModel.pendingEmail
                    )
                )
                .font(.zenMaruRegular(14, relativeTo: .footnote))
                .foregroundStyle(Color.onboardingBodyText)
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
        VStack(spacing: DSSpacing.gapMd) {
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
