import Foundation
import Observation

@Observable @MainActor
final class LoginViewModel {
    let signIn: SignInService

    var isLoading = false
    var errorMessage: String?
    var authResult: AuthResult?

    enum EmailFlowState {
        case idle
        case sending
        case waiting
        case passwordFallback
    }

    var emailFlowState: EmailFlowState = .idle
    var pendingEmail: String = ""
    var resendCooldownActive = false
    var cooldownTask: Task<Void, Never>?

    init(signIn: SignInService) {
        self.signIn = signIn
    }

    /// App/Session.swift builds the login screen from repositories until train 5 lands (guide park S3c).
    convenience init(
        authRepository: AuthRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        geoRepository: GeoRepositoryProtocol,
        session: SessionSigningOut
    ) {
        self.init(signIn: SignInService(
            authRepository: authRepository,
            userRepository: userRepository,
            geoRepository: geoRepository,
            session: session
        ))
    }

    var isAuthenticated: Bool { authResult != nil }

    // MARK: - Sign In Methods

    func signInWithGoogle(presenting window: Any) async {
        await attemptSignIn { try await self.signIn.signInWithGoogle(presenting: window) }
    }

    func signInWithApple(idToken: Data, nonce: String, realEmail: String?) async {
        await attemptSignIn { try await self.signIn.signInWithApple(idToken: idToken, nonce: nonce) }
    }

    func signInWithEmail(email: String, password: String, isNewAccount: Bool) async {
        await attemptSignIn {
            try await self.signIn.signInWithEmail(email: email, password: password, isNewAccount: isNewAccount)
        }
    }

    private func attemptSignIn(_ attempt: @escaping @MainActor () async throws -> AuthResult) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            authResult = try await attempt()
        } catch {
            authResult = nil
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Session

    func checkExistingSession() async -> AuthResult? {
        authResult = await signIn.resumeSession()
        return authResult
    }

    static func clearPersistedPendingEmail() {
        PreferenceStore.clearPendingSignInEmail()
    }

    func startResendCooldown() {
        cooldownTask?.cancel()
        resendCooldownActive = true
        cooldownTask = Task {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            resendCooldownActive = false
        }
    }

    // MARK: - Post-Login Routing

    func onLogin(appState: AppState) async {
        guard let uid = authResult?.uid else { return }
        appState.currentFlow = await signIn.destination(afterSignInOf: uid)
    }
}

// MARK: - Magic Link & Password Fallback

extension LoginViewModel {

    // MARK: - Magic Link Flow

    func sendMagicLink(email: String) async {
        guard !isLoading else { return }
        guard email.contains("@") else {
            errorMessage = AppStrings.auth(
                "auth.error.invalid_email",
                defaultValue: "Please enter a valid email address."
            )
            return
        }
        isLoading = true
        errorMessage = nil
        emailFlowState = .sending

        do {
            try await signIn.sendSignInLink(toEmail: email)
            pendingEmail = email
            emailFlowState = .waiting
            startResendCooldown()
        } catch {
            errorMessage = error.localizedDescription
            emailFlowState = .idle
        }
        isLoading = false
    }

    func handleMagicLink(url: URL) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        do {
            guard let result = try await signIn.signInWithEmailLink(url) else {
                errorMessage = AppStrings.auth(
                    "auth.error.link_expired",
                    defaultValue: "The sign-in link has expired. Please try again."
                )
                emailFlowState = .idle
                isLoading = false
                return
            }
            authResult = result
            emailFlowState = .idle
        } catch {
            authResult = nil
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func resendMagicLink() async {
        guard !resendCooldownActive else { return }
        await sendMagicLink(email: pendingEmail)
    }

    // MARK: - Password Fallback

    func showPasswordFallback() {
        emailFlowState = .passwordFallback
    }

    func hidePasswordFallback() {
        emailFlowState = .waiting
    }

    func passwordFallbackSignIn(email: String, password: String) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        do {
            authResult = try await signIn.signInOrCreateAccount(email: email, password: password)
            emailFlowState = .idle
        } catch {
            authResult = nil
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func resetToIdle() {
        emailFlowState = .idle
        pendingEmail = ""
        cooldownTask?.cancel()
        resendCooldownActive = false
        errorMessage = nil
        Self.clearPersistedPendingEmail()
    }
}
