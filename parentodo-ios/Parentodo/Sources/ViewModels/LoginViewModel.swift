import AppTrackingTransparency
import Foundation
import Observation

@Observable @MainActor
final class LoginViewModel {
    private let authRepository: AuthRepositoryProtocol
    private let userRepository: UserRepositoryProtocol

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
    private var cooldownTask: Task<Void, Never>?

    private static let pendingEmailKey = "com.parentodo.pendingSignInEmail"

    var attStatusProvider: () -> String = {
        ATTrackingManager.trackingAuthorizationStatus.statusString
    }

    init(authRepository: AuthRepositoryProtocol, userRepository: UserRepositoryProtocol) {
        self.authRepository = authRepository
        self.userRepository = userRepository
    }

    var isAuthenticated: Bool { authResult != nil }

    // MARK: - Sign In Methods

    func signInWithGoogle(presenting window: Any) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await authRepository.signInWithGoogle(presenting: window)
            try await userRepository.createOrUpdateUser(from: result, attStatus: "notDetermined")
            authResult = result
            CrashLogger.setUserID(result.uid)
            CrashLogger.setCustomValue(result.providerID, forKey: "auth_provider")
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func signInWithApple(idToken: Data, nonce: String) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await authRepository.signInWithApple(idToken: idToken, nonce: nonce)
            try await userRepository.createOrUpdateUser(from: result, attStatus: "notDetermined")
            authResult = result
            CrashLogger.setUserID(result.uid)
            CrashLogger.setCustomValue(result.providerID, forKey: "auth_provider")
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func signInWithEmail(email: String, password: String, isNewAccount: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            let result: AuthResult
            if isNewAccount {
                result = try await authRepository.createAccountWithEmail(email: email, password: password)
            } else {
                result = try await authRepository.signInWithEmail(email: email, password: password)
            }
            try await userRepository.createOrUpdateUser(from: result, attStatus: "notDetermined")
            authResult = result
            CrashLogger.setUserID(result.uid)
            CrashLogger.setCustomValue(result.providerID, forKey: "auth_provider")
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Session

    func checkExistingSession(currentATTStatus: String) async -> AuthResult? {
        if let existing = authRepository.currentAuthResult() {
            try? await userRepository.createOrUpdateUser(from: existing, attStatus: currentATTStatus)
            authResult = existing
            CrashLogger.setUserID(existing.uid)
            CrashLogger.setCustomValue(existing.providerID, forKey: "auth_provider")
            return existing
        }
        return nil
    }

    // MARK: - UserDefaults Helpers

    private func savePendingEmail(_ email: String) {
        UserDefaults.standard.set(email, forKey: Self.pendingEmailKey)
    }

    private func loadPendingEmail() -> String? {
        UserDefaults.standard.string(forKey: Self.pendingEmailKey)
    }

    private func clearPendingEmail() {
        UserDefaults.standard.removeObject(forKey: Self.pendingEmailKey)
    }

    // MARK: - Magic Link Flow

    func sendMagicLink(email: String) async {
        guard !isLoading else { return }
        guard email.contains("@") else {
            errorMessage = "Please enter a valid email address."
            return
        }
        isLoading = true
        errorMessage = nil
        emailFlowState = .sending

        do {
            try await authRepository.sendSignInLink(toEmail: email)
            pendingEmail = email
            savePendingEmail(email)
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

        guard let email = loadPendingEmail() else {
            errorMessage = "The sign-in link has expired. Please try again."
            emailFlowState = .idle
            isLoading = false
            return
        }

        do {
            let result = try await authRepository.signInWithEmailLink(email: email, link: url.absoluteString)
            try await completeAuth(result)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func resendMagicLink() async {
        guard !resendCooldownActive else { return }
        await sendMagicLink(email: pendingEmail)
    }

    private func startResendCooldown() {
        cooldownTask?.cancel()
        resendCooldownActive = true
        cooldownTask = Task {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            resendCooldownActive = false
        }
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
            // Try sign-in first
            let result = try await authRepository.signInWithEmail(email: email, password: password)
            try await completeAuth(result)
        } catch let error as NSError where error.code == 17011 {
            // User not found — try creating account
            do {
                let result = try await authRepository.createAccountWithEmail(email: email, password: password)
                try await completeAuth(result)
            } catch {
                errorMessage = error.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func completeAuth(_ result: AuthResult) async throws {
        let attStatus = attStatusProvider()
        try await userRepository.createOrUpdateUser(from: result, attStatus: attStatus)
        clearPendingEmail()
        emailFlowState = .idle
        authResult = result
        CrashLogger.setUserID(result.uid)
        CrashLogger.setCustomValue(result.providerID, forKey: "auth_provider")
    }

    func resetToIdle() {
        emailFlowState = .idle
        pendingEmail = ""
        cooldownTask?.cancel()
        resendCooldownActive = false
        errorMessage = nil
        clearPendingEmail()
    }

    // MARK: - Post-Login Routing

    func onLogin(appState: AppState) async {
        guard let uid = authResult?.uid else { return }
        let onboarded = await userRepository.checkOnboarded(uid: uid)
        if onboarded {
            if attStatusProvider() == "notDetermined" {
                appState.currentFlow = .att
            } else {
                appState.currentFlow = .main
            }
        } else {
            appState.currentFlow = .onboarding
        }
    }
}
