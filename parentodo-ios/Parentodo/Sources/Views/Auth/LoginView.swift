import SwiftUI
import UIKit
import AuthenticationServices

struct LoginView: View {
    @Bindable var viewModel: LoginViewModel
    let authRepository: AuthRepositoryProtocol
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var rootViewController: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.rootViewController
    }

    @State private var emailText = ""
    @State private var passwordText = ""
    @State private var appleCoordinator = AppleSignInCoordinator()

    var body: some View {
        VStack(spacing: 0) {
            header
            Spacer(minLength: DSSpacing.space16)
            LoginSheet(
                viewModel: viewModel,
                emailText: $emailText,
                passwordText: $passwordText,
                onAppleSignIn: { Task { await handleAppleSignIn() } },
                onGoogleSignIn: startGoogleSignIn,
                onSendLink: { Task { await viewModel.sendMagicLink(email: emailText) } }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            heroBackground
        }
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

    // MARK: - Hero

    @ViewBuilder
    private var heroBackground: some View {
        Group {
            if let heroImage = ImageAsset.startHero.image {
                heroImage
                    .resizable()
                    .scaledToFill()
            } else {
                DSColor.surfaceHero
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var header: some View {
        VStack(spacing: DSSpacing.space8) {
            Text(AppStrings.common("app.name", defaultValue: "ParenTodo"))
                .font(.zenMaru(DSFont.displayBrand, relativeTo: .largeTitle))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(DSColor.inkHero)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)

            Text(AppStrings.auth("auth.sign_in.prompt", defaultValue: "Please sign in"))
                .font(.zenMaru(DSFont.titleCard, relativeTo: .title3))
                .foregroundStyle(DSColor.inkHero)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, dynamicTypeSize.isAccessibilitySize ? DSSpacing.space32 : 72)
        .padding(.horizontal, DSSpacing.space24)
    }

    // MARK: - Google Sign-In

    private func startGoogleSignIn() {
        guard let vc = rootViewController else { return }
        Task {
            CrashLogger.debugLog("[Auth] Google sign-in starting")
            await viewModel.signInWithGoogle(presenting: vc)
            let uid = viewModel.authResult?.uid ?? "nil"
            let err = viewModel.errorMessage ?? "none"
            CrashLogger.debugLog("[Auth] Google done: auth=\(viewModel.isAuthenticated) uid=\(uid) err=\(err)")
            if viewModel.isAuthenticated {
                CrashLogger.debugLog("[Auth] Google direct navigation")
                appState.currentUserUID = viewModel.authResult?.uid
                await viewModel.onLogin(appState: appState)
                CrashLogger.debugLog("[Auth] onLogin done, flow=\(appState.currentFlow)")
            }
        }
    }

    // MARK: - Apple Sign-In

    private func handleAppleSignIn() async {
        let hashedNonce = authRepository.generateNonce()
        guard let rawNonce = authRepository.currentRawNonce() else {
            CrashLogger.log("Auth: Apple nonce is nil after generate")
            return
        }
        authRepository.clearNonce()
        CrashLogger.log("Auth: Apple sign-in starting")

        do {
            let authorization = try await appleCoordinator.signIn(hashedNonce: hashedNonce)

            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken else {
                CrashLogger.log("Auth: Apple credential missing token")
                viewModel.errorMessage = AppStrings.auth(
                    "auth.apple.missing_token",
                    defaultValue: "Apple Sign-In failed: missing token"
                )
                return
            }

            CrashLogger.log("Auth: Apple credential OK")
            await viewModel.signInWithApple(idToken: tokenData, nonce: rawNonce, realEmail: credential.email)

            if viewModel.isAuthenticated {
                appState.currentUserUID = viewModel.authResult?.uid
                await viewModel.onLogin(appState: appState)
            }
        } catch let error as ASAuthorizationError where error.code == .canceled {
            CrashLogger.log("Auth: Apple sign-in canceled by user")
        } catch {
            CrashLogger.log("Auth: Apple sign-in failed: \(error.localizedDescription)")
            viewModel.errorMessage = error.localizedDescription
        }
    }
}
