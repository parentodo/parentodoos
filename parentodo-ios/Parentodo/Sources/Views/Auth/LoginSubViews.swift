import SwiftUI

// MARK: - Email Idle State (enter email + send link)

struct EmailIdleView: View {
    @Binding var emailText: String
    let isLoading: Bool
    let onSend: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            TextField("Email", text: $emailText)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .autocapitalization(.none)
                .padding()
                .background(Color.parentodoLighterGrey.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 12))

            Button {
                onSend()
            } label: {
                Text("Send sign-in link")
                    .font(.zenMaruMedium(16))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color.parentodoPink)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isLoading || emailText.isEmpty)
        }
    }
}

// MARK: - Email Waiting State (link sent, resend/fallback)

struct EmailWaitingView: View {
    @Bindable var viewModel: LoginViewModel
    @Binding var passwordText: String
    let onResetEmail: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "envelope.badge")
                .font(.system(size: 40))
                .foregroundStyle(Color.parentodoPink)

            Text("Check your email")
                .font(.zenMaruMedium(16))
                .foregroundStyle(Color.parentodoText)

            Text("A link was sent to \(viewModel.pendingEmail)")
                .font(.zenMaruRegular(14))
                .foregroundStyle(Color.parentodoTextSecondary)
                .multilineTextAlignment(.center)

            Button {
                Task { await viewModel.resendMagicLink() }
            } label: {
                Text("Resend")
                    .font(.zenMaruMedium(16))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        viewModel.resendCooldownActive
                            ? Color.parentodoLighterGrey : Color.parentodoPink
                    )
                    .foregroundStyle(
                        viewModel.resendCooldownActive
                            ? Color.parentodoTextSecondary : .white
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(viewModel.resendCooldownActive || viewModel.isLoading)

            Button {
                onResetEmail()
            } label: {
                Text("Change email address")
                    .font(.zenMaruRegular(14))
                    .foregroundStyle(Color.parentodoPink)
            }

            Button {
                viewModel.showPasswordFallback()
            } label: {
                Text("Sign in with password")
                    .font(.zenMaruRegular(14))
                    .foregroundStyle(Color.parentodoTextSecondary)
            }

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
        VStack(spacing: 12) {
            SecureField("Password", text: $passwordText)
                .textContentType(.password)
                .padding()
                .background(Color.parentodoLighterGrey.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 12))

            Button {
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
            } label: {
                Text("Continue")
                    .font(.zenMaruMedium(16))
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Color.parentodoPink)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(viewModel.isLoading || passwordText.isEmpty)

            Button {
                viewModel.hidePasswordFallback()
            } label: {
                Text("Back to link")
                    .font(.zenMaruRegular(14))
                    .foregroundStyle(Color.parentodoPink)
            }
        }
    }
}
