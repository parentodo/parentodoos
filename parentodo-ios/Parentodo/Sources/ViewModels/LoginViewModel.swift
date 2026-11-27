import AppTrackingTransparency
import Foundation
import Observation

@Observable @MainActor
final class LoginViewModel {
    let authRepository: AuthRepositoryProtocol
    private let userRepository: UserRepositoryProtocol
    private let geoRepository: GeoRepositoryProtocol
    private let session: SessionSigningOut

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

    private static let pendingEmailKey = PreferenceStore.pendingSignInEmailKey

    var attStatusProvider: () -> String = {
        ATTrackingManager.trackingAuthorizationStatus.statusString
    }

    init(
        authRepository: AuthRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        geoRepository: GeoRepositoryProtocol,
        session: SessionSigningOut
    ) {
        self.authRepository = authRepository
        self.userRepository = userRepository
        self.geoRepository = geoRepository
        self.session = session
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
            CrashLogger.record(DiagnosticEvent(error: error, context: [
                "flow": "signInWithApple",
                "provider": "apple"
            ]))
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
        try await prepareSession(for: result.uid)
        try await refuseDeletedAccount(uid: result.uid)
        let geo = await geoRepository.fetchLoginCity()
        try await userRepository.createOrUpdateUser(
            from: result, loginCity: geo?.city, loginCountry: geo?.country
        )
        authResult = result
        CrashLogger.setUserID(result.uid)
        CrashLogger.setCustomValue(result.providerID, forKey: "auth_provider")
    }

    /// r4 N7: another owner's data that cannot be erased keeps this uid out. The sign-out keeps that data
    /// and its owner, and the next sign-in tries the erase again.
    private func prepareSession(for uid: String) async throws {
        do {
            try await session.prepareForSignIn(uid: uid)
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["flow": "prepareSession"]))
            try? await session.signOut(reason: .sessionInvalid)
            authResult = nil
            throw error
        }
    }

    /// The deleted account's token stays valid for up to an hour, so the fence decides, not Auth.
    private func refuseDeletedAccount(uid: String) async throws {
        guard try await userRepository.isAccountDeletionRequested(uid: uid) else { return }
        do {
            try await session.signOut(reason: .accountDeleted(AccountDeletionNotice(state: .alreadyRequested)))
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["flow": "refuseDeletedAccount"]))
        }
        authResult = nil
        throw AccountDeletionRequested()
    }

    // MARK: - Session

    func checkExistingSession() async -> AuthResult? {
        guard let existing = await validatedSession() else { return nil }
        do {
            try await finalizeUser(existing)
        } catch is AccountDeletionRequested {
            return nil
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: [
                "flow": "checkExistingSession",
                "provider": existing.providerID,
                "uid": String(existing.uid.prefix(8))
            ]))
            authResult = existing
            CrashLogger.setUserID(existing.uid)
            CrashLogger.setCustomValue(
                existing.providerID, forKey: "auth_provider"
            )
        }
        return existing
    }

    /// The persisted user to resume, or nil when there is none or the session has ended.
    private func validatedSession() async -> AuthResult? {
        // r3 B4: name the data's owner while Firebase still has a current user; a refresh that ends the
        // session signs the user out before it throws.
        if let current = authRepository.currentAuthResult() {
            do { try await prepareSession(for: current.uid) } catch { return nil }
        }
        do {
            return try await authRepository.validateCurrentSession()
        } catch let ended as SessionEnded {
            CrashLogger.record(DiagnosticEvent(error: ended, context: [
                "flow": "checkExistingSession",
                "action": "validateCurrentSession"
            ]))
            try? await session.signOut(reason: ended.accountGone ? .accountGone : .sessionInvalid)
            authResult = nil
            return nil
        } catch {
            // Offline or transient (r1 B1): signing out here would erase the device and its unsynced writes.
            CrashLogger.record(DiagnosticEvent(error: error, context: [
                "flow": "checkExistingSession",
                "action": "validateCurrentSessionDeferred"
            ]))
            return authRepository.currentAuthResult()
        }
    }

    // MARK: - Pending Email Persistence

    func savePendingEmail(_ email: String) {
        PreferenceStore.savePendingSignInEmail(email)
    }

    func loadPendingEmail() -> String? {
        PreferenceStore.pendingSignInEmail()
    }

    func clearPendingEmail() {
        Self.clearPersistedPendingEmail()
    }

    static func clearPersistedPendingEmail() {
        PreferenceStore.clearPendingSignInEmail()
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
            errorMessage = AppStrings.auth(
                "auth.error.link_expired",
                defaultValue: "The sign-in link has expired. Please try again."
            )
            emailFlowState = .idle
            isLoading = false
            return
        }

        do {
            let result = try await authRepository.signInWithEmailLink(
                email: email, link: url.absoluteString
            )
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
            let result = try await authRepository.signInWithEmail(
                email: email, password: password
            )
            try await completeAuth(result)
        } catch let error as NSError where error.code == 17011 {
            // User not found -- try creating account
            do {
                let result = try await authRepository.createAccountWithEmail(
                    email: email, password: password
                )
                try await completeAuth(result)
            } catch {
                errorMessage = error.localizedDescription
            }
        } catch {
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
        clearPendingEmail()
    }
}
