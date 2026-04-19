import AppTrackingTransparency
import Foundation
import Observation

@Observable @MainActor
final class LoginViewModel {
    let authRepository: AuthRepositoryProtocol
    private let userRepository: UserRepositoryProtocol
    private let geoRepository: GeoRepositoryProtocol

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

    private static let pendingEmailKey = "com.parentodo.pendingSignInEmail"

    var attStatusProvider: () -> String = {
        ATTrackingManager.trackingAuthorizationStatus.statusString
    }

    init(
        authRepository: AuthRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        geoRepository: GeoRepositoryProtocol
    ) {
        self.authRepository = authRepository
        self.userRepository = userRepository
        self.geoRepository = geoRepository
    }

    var isAuthenticated: Bool { authResult != nil }

    // MARK: - Sign In Methods

    func signInWithGoogle(presenting window: Any) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await authRepository.signInWithGoogle(presenting: window)
            try await finalizeUser(result)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func signInWithApple(idToken: Data, nonce: String, realEmail: String?) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await authRepository.signInWithApple(
                idToken: idToken, nonce: nonce
            )
            try await finalizeUser(result)
        } catch {
            CrashLogger.recordError(error, context: [
                "flow": "signInWithApple",
                "provider": "apple"
            ])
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
                result = try await authRepository.createAccountWithEmail(
                    email: email, password: password
                )
            } else {
                result = try await authRepository.signInWithEmail(
                    email: email, password: password
                )
            }
            try await finalizeUser(result)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Finalize

    func finalizeUser(_ result: AuthResult) async throws {
        let geo = await geoRepository.fetchLoginCity()
        try await userRepository.createOrUpdateUser(
            from: result, loginCity: geo?.city, loginCountry: geo?.country
        )
        authResult = result
        CrashLogger.setUserID(result.uid)
        CrashLogger.setCustomValue(result.providerID, forKey: "auth_provider")
    }

    // MARK: - Session

    func checkExistingSession() async -> AuthResult? {
        guard let existing = authRepository.currentAuthResult() else {
            return nil
        }
        do {
            try await finalizeUser(existing)
        } catch {
            CrashLogger.recordError(error, context: [
                "flow": "checkExistingSession",
                "provider": existing.providerID,
                "uid": String(existing.uid.prefix(8))
            ])
            authResult = existing
            CrashLogger.setUserID(existing.uid)
            CrashLogger.setCustomValue(
                existing.providerID, forKey: "auth_provider"
            )
        }
        return existing
    }

    // MARK: - UserDefaults Helpers

    func savePendingEmail(_ email: String) {
        UserDefaults.standard.set(email, forKey: Self.pendingEmailKey)
    }

    func loadPendingEmail() -> String? {
        UserDefaults.standard.string(forKey: Self.pendingEmailKey)
    }

    func clearPendingEmail() {
        UserDefaults.standard.removeObject(forKey: Self.pendingEmailKey)
    }

    // MARK: - Auth Completion

    func completeAuth(_ result: AuthResult) async throws {
        try await finalizeUser(result)
        clearPendingEmail()
        emailFlowState = .idle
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
