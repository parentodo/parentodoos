import Foundation

/// Deleting the signed-in account: the re-login the server asks for, the Apple token revocation, the
/// deleteAccount callable, then the sign-out that erases this device. One instance serves one deletion screen.
@MainActor
final class AccountDeletionService {
    enum Outcome: Equatable {
        case needsReauthentication(AccountSignInProvider)
        /// The account is gone on the server. The notice is set when the local sign-out failed, so the
        /// session never showed it and the screen must.
        case deleted(unshownNotice: AccountDeletionNotice?)
    }

    enum Reauthentication {
        case password(String)
        case google(presenting: Any)
        case apple(idToken: Data, nonce: String, authorizationCode: String?)
    }

    struct ReauthenticationFailed: Error {}
    /// The server asked for a new sign-in again right after one.
    struct ReauthenticationRefused: Error {}

    private let authRepository: AuthRepositoryProtocol
    private let userRepository: UserRepositoryProtocol
    private let session: SessionSigningOut
    /// Set once the Apple re-login ran: the authorization code exists only then.
    private var appleRevocation: AppleRevocation?
    private var hasReauthenticated = false

    init(authRepository: AuthRepositoryProtocol, userRepository: UserRepositoryProtocol, session: SessionSigningOut) {
        self.authRepository = authRepository
        self.userRepository = userRepository
        self.session = session
    }

    func beginAppleReauth() -> AppleNonce? { authRepository.takeAppleNonce() }

    func requestDeletion(predicted: AccountFamilyCase?) async throws -> Outcome {
        let provider = try await authRepository.signInProvider()
        if provider == .apple, appleRevocation == nil {
            return .needsReauthentication(.apple)
        }
        return try await submit(provider: provider, predicted: predicted)
    }

    func reauthenticateAndDelete(
        _ reauthentication: Reauthentication, predicted: AccountFamilyCase?
    ) async throws -> Outcome {
        do {
            try await reauthenticate(reauthentication)
        } catch {
            throw ReauthenticationFailed()
        }
        hasReauthenticated = true
        let provider = try await authRepository.signInProvider()
        return try await submit(provider: provider, predicted: predicted)
    }

    func sendReauthenticationLink() async throws {
        try await authRepository.sendReauthenticationLink()
        PreferenceStore.setAccountDeletionReauthPending(true)
    }

    /// The emailed link came back. The link alone deletes nothing: the user confirms the deletion again.
    func completeLinkReauthentication(_ url: URL) async throws {
        do {
            try await authRepository.reauthenticateWithEmailLink(url.absoluteString)
        } catch {
            throw ReauthenticationFailed()
        }
        PreferenceStore.setAccountDeletionReauthPending(false)
        hasReauthenticated = true
    }

    // MARK: - Steps

    private func reauthenticate(_ reauthentication: Reauthentication) async throws {
        switch reauthentication {
        case .password(let password):
            try await authRepository.reauthenticateWithPassword(password)
        case .google(let window):
            try await authRepository.reauthenticateWithGoogle(presenting: window)
        case .apple(let idToken, let nonce, let authorizationCode):
            try await authRepository.reauthenticateWithApple(idToken: idToken, nonce: nonce)
            appleRevocation = await revokeAppleTokenRetryingOnce(authorizationCode)
        }
    }

    private func submit(provider: AccountSignInProvider, predicted: AccountFamilyCase?) async throws -> Outcome {
        // The server reads auth_time from the token, so it must see the one the re-login produced.
        _ = try await authRepository.validateCurrentSession()
        switch try await userRepository.requestAccountDeletion(appleRevocation: appleRevocation ?? .notApple) {
        case .reauthenticationRequired:
            if hasReauthenticated { throw ReauthenticationRefused() }
            return .needsReauthentication(provider)
        case .completed(let cases):
            return await signOut(.deleted, cases: cases, predicted: predicted)
        case .inProgress(let cases):
            return await signOut(.finishingSoon, cases: cases, predicted: predicted)
        }
    }

    /// App Review rejects a deletion that can fail closed, so a failed revocation is recorded and the
    /// deletion goes on.
    private func revokeAppleTokenRetryingOnce(_ authorizationCode: String?) async -> AppleRevocation {
        guard let authorizationCode else { return .failed }
        for _ in 0..<2 {
            do {
                try await authRepository.revokeAppleToken(authorizationCode: authorizationCode)
                return .revoked
            } catch {
                CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "revokeAppleToken"]))
            }
        }
        return .failed
    }

    /// The account is gone on the server, so the app ends at the login screen even when the local
    /// sign-out fails; the fence signs that session out at the next launch.
    private func signOut(
        _ state: AccountDeletionNotice.State, cases: [AccountFamilyCase], predicted: AccountFamilyCase?
    ) async -> Outcome {
        let notice = AccountDeletionNotice(
            state: state,
            familyCases: cases,
            includesUnpredictedFamily: cases.contains { $0 != .formerMember && $0 != predicted }
        )
        do {
            try await session.signOut(reason: .accountDeleted(notice))
            return .deleted(unshownNotice: nil)
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "signOutAfterDeletion"]))
            return .deleted(unshownNotice: notice)
        }
    }
}
