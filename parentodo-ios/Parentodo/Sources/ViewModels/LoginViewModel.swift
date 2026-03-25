import Foundation
import Observation

@Observable @MainActor
final class LoginViewModel {
    private let authRepository: AuthRepositoryProtocol
    private let userRepository: UserRepositoryProtocol

    var isLoading = false
    var errorMessage: String?
    var authResult: AuthResult?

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
}
