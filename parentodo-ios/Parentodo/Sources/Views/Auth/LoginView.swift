import SwiftUI
import UIKit
import AuthenticationServices

// swiftlint:disable:next type_body_length
struct LoginView: View {
    @Bindable var viewModel: LoginViewModel
    let authRepository: AuthRepositoryProtocol
    @Environment(AppState.self) private var appState

    private var rootViewController: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.rootViewController
    }

    @State private var emailText = ""
    @State private var passwordText = ""
    @State private var appleCoordinator = AppleSignInCoordinator()

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image("start_hero")
                .resizable()
                .scaledToFit()
                .frame(height: 120)

            Text("Parentodo")
                .font(.zenMaru(32))
                .foregroundStyle(Color.parentodoPink)

            Text("Please sign in")
                .font(.zenMaruMedium(16))
                .foregroundStyle(Color.parentodoText)

            VStack(spacing: 16) {
                // Google Sign-In (custom, matching Apple button style)
                Button {
                    if let vc = rootViewController {
                        Task {
                            CrashLogger.debugLog("[Auth] Google sign-in starting")
                            await viewModel.signInWithGoogle(presenting: vc)
                            let uid = viewModel.authResult?.uid ?? "nil"
                            let err = viewModel.errorMessage ?? "none"
                            CrashLogger.debugLog(
                                "[Auth] Google done — auth=\(viewModel.isAuthenticated) uid=\(uid) err=\(err)"
                            )
                            // Navigate directly — onChange(of: isAuthenticated) may not fire
                            // reliably for auth flows initiated outside SwiftUI lifecycle (#45).
                            if viewModel.isAuthenticated {
                                CrashLogger.debugLog("[Auth] Google direct navigation → onLogin")
                                appState.currentUserUID = viewModel.authResult?.uid
                                await viewModel.onLogin(appState: appState)
                                CrashLogger.debugLog("[Auth] Google onLogin done — flow=\(appState.currentFlow)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image("google_logo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 18, height: 18)
                        Text("Sign in with Google")
                            .font(.system(size: 18, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(.white)
                    .foregroundStyle(.black.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.black.opacity(0.2), lineWidth: 1)
                    )
                }
                .disabled(viewModel.isLoading)

                // Apple Sign-In — uses ASAuthorizationController directly to avoid
                // SignInWithAppleButton's onCompletion disconnect on re-login (#45).
                AppleSignInButton {
                    Task { await handleAppleSignIn() }
                }
                .frame(height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .disabled(viewModel.isLoading)

                // Divider
                HStack {
                    Rectangle().frame(height: 1).foregroundStyle(Color.parentodoLighterGrey)
                    Text("or")
                        .font(.zenMaruRegular(13))
                        .foregroundStyle(Color.parentodoTextSecondary)
                    Rectangle().frame(height: 1).foregroundStyle(Color.parentodoLighterGrey)
                }

                // Email Magic Link Flow
                Group {
                    if viewModel.emailFlowState == .idle || viewModel.emailFlowState == .sending {
                        VStack(spacing: 12) {
                            TextField("Email", text: $emailText)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .autocapitalization(.none)
                                .padding()
                                .background(Color.parentodoLighterGrey.opacity(0.5))
                                .clipShape(RoundedRectangle(cornerRadius: 12))

                            Button {
                                Task { await viewModel.sendMagicLink(email: emailText) }
                            } label: {
                                Text("Send sign-in link")
                                    .font(.zenMaruMedium(16))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 50)
                                    .background(Color.parentodoPink)
                                    .foregroundStyle(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .disabled(viewModel.isLoading || emailText.isEmpty)
                        }
                    } else {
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
                                viewModel.resetToIdle()
                                emailText = ""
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
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                            }
                        }
                    }
                }
                .animation(.easeInOut(duration: 0.3), value: viewModel.emailFlowState)
            }

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.zenMaruRegular(13))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            if viewModel.isLoading {
                ProgressView()
            }

            Spacer()
        }
        .padding(.horizontal, 32)
        .task {
            if viewModel.isAuthenticated, authRepository.currentAuthResult() != nil {
                appState.currentUserUID = viewModel.authResult?.uid
                await viewModel.onLogin(appState: appState)
            }
        }
        .onChange(of: viewModel.isAuthenticated) { _, isAuth in
            if isAuth {
                CrashLogger.debugLog(
                    "[Auth] onChange fired — auth=true uid=\(viewModel.authResult?.uid ?? "nil")"
                )
                appState.currentUserUID = viewModel.authResult?.uid
                Task { await viewModel.onLogin(appState: appState) }
            }
        }
        .onChange(of: appState.pendingMagicLinkURL) { _, url in
            if let url {
                Task { await viewModel.handleMagicLink(url: url) }
                appState.pendingMagicLinkURL = nil
            }
        }
    }

    // MARK: - Apple Sign-In (ASAuthorizationController)

    private func handleAppleSignIn() async {
        let hashedNonce = authRepository.generateNonce()
        guard let rawNonce = authRepository.currentRawNonce() else {
            CrashLogger.log("Auth: Apple nonce is nil after generate")
            return
        }
        authRepository.clearNonce()
        CrashLogger.log("Auth: Apple sign-in starting")

        do {
            let authorization = try await appleCoordinator.signIn(
                hashedNonce: hashedNonce
            )

            guard let credential = authorization.credential
                    as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken else {
                CrashLogger.log("Auth: Apple credential missing token")
                viewModel.errorMessage = "Apple Sign-In failed: missing token"
                return
            }

            CrashLogger.log("Auth: Apple credential OK")
            await viewModel.signInWithApple(
                idToken: tokenData,
                nonce: rawNonce,
                realEmail: credential.email
            )

            // Navigate directly — onChange(of: isAuthenticated) may not fire
            // for UIViewRepresentable-initiated tasks (#45).
            if viewModel.isAuthenticated {
                appState.currentUserUID = viewModel.authResult?.uid
                await viewModel.onLogin(appState: appState)
            }
        } catch let error as ASAuthorizationError
            where error.code == .canceled {
            CrashLogger.log("Auth: Apple sign-in canceled by user")
        } catch {
            CrashLogger.log("Auth: Apple sign-in failed: \(error.localizedDescription)")
            viewModel.errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Apple Sign-In Button (visual wrapper)

/// UIViewRepresentable wrapper for ASAuthorizationAppleIDButton.
/// Provides Apple's standard button appearance while decoupling the
/// authorization flow from SwiftUI's view lifecycle.
private struct AppleSignInButton: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(type: .signIn, style: .black)
        button.cornerRadius = 12
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: ASAuthorizationAppleIDButton, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    final class Coordinator {
        let action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tapped() { action() }
    }
}
