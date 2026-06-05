import SwiftUI
import UIKit
import AuthenticationServices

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

            Text(AppStrings.localized("app.name", defaultValue: "Parentodo"))
                .font(.zenMaru(32))
                .foregroundStyle(Color.parentodoPink)

            Text(AppStrings.localized("auth.sign_in.prompt", defaultValue: "Please sign in"))
                .font(.zenMaruMedium(16))
                .foregroundStyle(Color.parentodoText)

            oauthButtons
            emailSection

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
            if viewModel.isAuthenticated,
               authRepository.currentAuthResult() != nil {
                appState.currentUserUID = viewModel.authResult?.uid
                await viewModel.onLogin(appState: appState)
            }
        }
        .onChange(of: appState.pendingMagicLinkURL) { _, url in
            if let url {
                Task {
                    await viewModel.handleMagicLink(url: url)
                    if viewModel.isAuthenticated {
                        appState.currentUserUID = viewModel.authResult?.uid
                        await viewModel.onLogin(appState: appState)
                    }
                }
                appState.pendingMagicLinkURL = nil
            }
        }
    }

    // MARK: - OAuth Buttons

    @ViewBuilder
    private var oauthButtons: some View {
        VStack(spacing: 16) {
            googleButton
            appleButton
        }
    }

    // MARK: - Email Section

    @ViewBuilder
    private var emailSection: some View {
        VStack(spacing: 16) {
            HStack {
                Rectangle().frame(height: 1)
                    .foregroundStyle(Color.parentodoLighterGrey)
                Text(AppStrings.localized("auth.divider.or", defaultValue: "or"))
                    .font(.zenMaruRegular(13))
                    .foregroundStyle(Color.parentodoTextSecondary)
                Rectangle().frame(height: 1)
                    .foregroundStyle(Color.parentodoLighterGrey)
            }

            Group {
                if viewModel.emailFlowState == .idle
                    || viewModel.emailFlowState == .sending {
                    EmailIdleView(
                        emailText: $emailText,
                        isLoading: viewModel.isLoading
                    ) {
                        Task {
                            await viewModel.sendMagicLink(email: emailText)
                        }
                    }
                } else {
                    EmailWaitingView(
                        viewModel: viewModel,
                        passwordText: $passwordText
                    ) {
                        viewModel.resetToIdle()
                        emailText = ""
                    }
                }
            }
            .animation(
                .easeInOut(duration: 0.3),
                value: viewModel.emailFlowState
            )
        }
    }

    // MARK: - Google Button

    @ViewBuilder
    private var googleButton: some View {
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
                    if viewModel.isAuthenticated {
                        CrashLogger.debugLog("[Auth] Google direct navigation")
                        appState.currentUserUID = viewModel.authResult?.uid
                        await viewModel.onLogin(appState: appState)
                        CrashLogger.debugLog(
                            "[Auth] Google onLogin done — flow=\(appState.currentFlow)"
                        )
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image("google_logo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                Text(AppStrings.localized("auth.google.sign_in", defaultValue: "Sign in with Google"))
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
    }

    // MARK: - Apple Button

    @ViewBuilder
    private var appleButton: some View {
        AppleSignInButton {
            Task { await handleAppleSignIn() }
        }
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .disabled(viewModel.isLoading)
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
                viewModel.errorMessage = AppStrings.localized(
                    "auth.apple.missing_token",
                    defaultValue: "Apple Sign-In failed: missing token"
                )
                return
            }

            CrashLogger.log("Auth: Apple credential OK")
            await viewModel.signInWithApple(
                idToken: tokenData,
                nonce: rawNonce,
                realEmail: credential.email
            )

            if viewModel.isAuthenticated {
                appState.currentUserUID = viewModel.authResult?.uid
                await viewModel.onLogin(appState: appState)
            }
        } catch let error as ASAuthorizationError
            where error.code == .canceled {
            CrashLogger.log("Auth: Apple sign-in canceled by user")
        } catch {
            CrashLogger.log(
                "Auth: Apple sign-in failed: \(error.localizedDescription)"
            )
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
        let button = ASAuthorizationAppleIDButton(
            type: .signIn, style: .black
        )
        button.cornerRadius = 12
        button.addTarget(
            context.coordinator,
            action: #selector(Coordinator.tapped),
            for: .touchUpInside
        )
        return button
    }

    func updateUIView(
        _ uiView: ASAuthorizationAppleIDButton, context: Context
    ) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    final class Coordinator {
        let action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func tapped() { action() }
    }
}
