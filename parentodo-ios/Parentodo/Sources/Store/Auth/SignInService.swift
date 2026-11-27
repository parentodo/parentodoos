import AppTrackingTransparency
import Foundation

/// The sign-in paths, the launch resume and the post-login route: every repository call and session rule behind
/// the login screen. The screen keeps only what it shows.
@MainActor
final class SignInService {
    private let authRepository: AuthRepositoryProtocol
    private let userRepository: UserRepositoryProtocol
    private let geoRepository: GeoRepositoryProtocol
    private let session: SessionSigningOut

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

    var hasSignedInUser: Bool { authRepository.currentAuthResult() != nil }

    func beginAppleSignIn() -> AppleNonce? { authRepository.takeAppleNonce() }

    // MARK: - Sign-in paths

    func signInWithGoogle(presenting window: Any) async throws -> AuthResult {
        try await finalize(authRepository.signInWithGoogle(presenting: window))
    }

    func signInWithApple(idToken: Data, nonce: String) async throws -> AuthResult {
        do {
            return try await finalize(authRepository.signInWithApple(idToken: idToken, nonce: nonce))
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: [
                "flow": "signInWithApple",
                "provider": "apple"
            ]))
            throw error
        }
    }

    func signInWithEmail(email: String, password: String, isNewAccount: Bool) async throws -> AuthResult {
        if isNewAccount {
            return try await finalize(authRepository.createAccountWithEmail(email: email, password: password))
        }
        return try await finalize(authRepository.signInWithEmail(email: email, password: password))
    }

    /// Remembers the address on this device: the link that comes back carries no email.
    func sendSignInLink(toEmail email: String) async throws {
        try await authRepository.sendSignInLink(toEmail: email)
        PreferenceStore.savePendingSignInEmail(email)
    }

    /// nil when this device sent no link, or its pending address is gone.
    func signInWithEmailLink(_ url: URL) async throws -> AuthResult? {
        guard let email = PreferenceStore.pendingSignInEmail() else { return nil }
        let result = try await authRepository.signInWithEmailLink(email: email, link: url.absoluteString)
        return try await finishLinkFlow(result)
    }

    /// The password form behind the link flow: signs in, or creates the account when none exists.
    func signInOrCreateAccount(email: String, password: String) async throws -> AuthResult {
        let result: AuthResult
        do {
            result = try await authRepository.signInWithEmail(email: email, password: password)
        } catch let error as NSError where error.code == Self.userNotFoundCode {
            result = try await authRepository.createAccountWithEmail(email: email, password: password)
        }
        return try await finishLinkFlow(result)
    }

    private static let userNotFoundCode = 17011

    private func finishLinkFlow(_ result: AuthResult) async throws -> AuthResult {
        try await finalize(result)
        PreferenceStore.clearPendingSignInEmail()
        return result
    }

    // MARK: - Finalize

    @discardableResult
    func finalize(_ result: AuthResult) async throws -> AuthResult {
        try await prepareSession(for: result.uid)
        try await refuseDeletedAccount(uid: result.uid)
        let geo = await geoRepository.fetchLoginCity()
        try await userRepository.createOrUpdateUser(
            from: result, loginCity: geo?.city, loginCountry: geo?.country
        )
        Self.identifyInCrashReports(result)
        return result
    }

    private static func identifyInCrashReports(_ result: AuthResult) {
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
        throw AccountDeletionRequested()
    }

    // MARK: - Launch

    /// The persisted user this launch resumes, or nil when there is none, the session ended, or the account's
    /// deletion was requested. A failed finalize still resumes: the user document is written at the next sign-in.
    func resumeSession() async -> AuthResult? {
        guard let existing = await validatedSession() else { return nil }
        do {
            try await finalize(existing)
        } catch is AccountDeletionRequested {
            return nil
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: [
                "flow": "checkExistingSession",
                "provider": existing.providerID,
                "uid": String(existing.uid.prefix(8))
            ]))
            Self.identifyInCrashReports(existing)
        }
        return existing
    }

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

    // MARK: - Route

    /// Where a signed-in user goes next: onboarding, the ATT prompt while its answer is undetermined, or Home.
    func destination(afterSignInOf uid: String) async -> AppState.AppFlow {
        guard await isOnboarded(uid: uid) else { return .onboarding }
        return attStatusProvider() == "notDetermined" ? .att : .main
    }

    func isOnboarded(uid: String) async -> Bool {
        await userRepository.checkOnboarded(uid: uid)
    }
}
