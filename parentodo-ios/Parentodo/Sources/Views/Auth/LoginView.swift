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
    @State private var appleNonceRaw: String?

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
                        Task { await viewModel.signInWithGoogle(presenting: vc) }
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

                // Apple Sign-In
                // NOTE: onRequest can fire multiple times due to SwiftUI re-renders.
                // Guard with @State to prevent nonce regeneration (causes mismatch).
                SignInWithAppleButton(.signIn) { request in
                    if appleNonceRaw == nil {
                        _ = authRepository.generateNonce()
                        appleNonceRaw = authRepository.currentRawNonce()
                        CrashLogger.log("Auth: Apple nonce generated (raw): \(appleNonceRaw!.prefix(8))...")
                    } else {
                        CrashLogger.log("Auth: Apple onRequest re-fired, reusing existing nonce")
                    }
                    request.requestedScopes = [.fullName, .email]
                    request.nonce = appleNonceRaw!.sha256HexDigest()
                } onCompletion: { result in
                    CrashLogger.log("Auth: Apple onCompletion fired")
                    guard let nonce = appleNonceRaw else {
                        CrashLogger.log("Auth: Apple nonce is nil — duplicate callback or race")
                        return
                    }
                    appleNonceRaw = nil
                    Task { @MainActor in
                        switch result {
                        case .success(let auth):
                            CrashLogger.log("Auth: Apple success, extracting credential")
                            if let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                               let tokenData = credential.identityToken {
                                let email = credential.email ?? "hidden"
                                CrashLogger.log("Auth: Apple credential OK, nonce: \(nonce.prefix(8))..., email: \(email)")
                                await viewModel.signInWithApple(idToken: tokenData, nonce: nonce, realEmail: credential.email)
                                CrashLogger.log("Auth: Apple signInWithApple returned, isAuthenticated=\(viewModel.isAuthenticated), error=\(viewModel.errorMessage ?? "nil")")
                            } else {
                                CrashLogger.log("Auth: Apple credential missing identityToken")
                                viewModel.errorMessage = "Apple Sign-In failed: missing token"
                            }
                        case .failure(let error):
                            CrashLogger.log("Auth: Apple sign-in failed: \(error.localizedDescription)")
                            viewModel.errorMessage = error.localizedDescription
                        }
                    }
                }
                .signInWithAppleButtonStyle(.black)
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
            // Handle case where user is already authenticated when LoginView appears
            // (e.g., after navigating back from onboarding with a persisted session).
            // onChange(of:) only fires on transitions, not initial values.
            // Also verify Firebase Auth has an active session — after logout, the old VM
            // may still have isAuthenticated=true but Firebase session is already cleared.
            if viewModel.isAuthenticated, authRepository.currentAuthResult() != nil {
                appState.currentUserUID = viewModel.authResult?.uid
                await viewModel.onLogin(appState: appState)
            }
        }
        .onChange(of: viewModel.isAuthenticated) { _, isAuth in
            if isAuth {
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
}
