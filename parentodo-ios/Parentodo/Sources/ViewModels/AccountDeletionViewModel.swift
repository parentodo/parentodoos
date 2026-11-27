import Foundation
import Observation

/// Settings > Account > Delete Account: re-login when the server asks for it, the Apple token
/// revocation, the deleteAccount callable, then the sign-out that erases this device.
@Observable @MainActor
final class AccountDeletionViewModel {
    /// What the open database says will happen to the family. The server decides; the notice after
    /// the deletion states what it did.
    enum Prediction: Equatable {
        case noFamily
        case shared
        case lastParent

        static func make(familyId: String?, members: [FamilyMemberInfo], currentUserUID: String?) -> Self {
            guard familyId != nil else { return .noFamily }
            let hasOtherParent = members.contains { member in
                member.isParent && !member.isArchived && !member.isDeleted
                    && member.userId != nil && member.userId != currentUserUID
            }
            return hasOtherParent ? .shared : .lastParent
        }

        var familyCase: AccountFamilyCase? {
            switch self {
            case .noFamily: nil
            case .shared: .shared
            case .lastParent: .lastParent
            }
        }
    }

    enum DeletionPhase: Equatable {
        case confirming
        case working
        case needsReauthentication(AccountSignInProvider)
    }

    struct ReauthenticationFailed: Error {}
    /// The server asked for a new sign-in again right after one.
    struct ReauthenticationRefused: Error {}

    private(set) var phase: DeletionPhase = .confirming
    private(set) var errorMessage: String?
    private(set) var reauthenticationLinkSent = false
    private(set) var reauthenticationConfirmed = false

    private let authRepository: AuthRepositoryProtocol
    private let userRepository: UserRepositoryProtocol
    private let session: SessionSigningOut
    private let appState: AppState
    /// Set once the Apple re-login ran: the authorization code exists only then.
    private var appleRevocation: AppleRevocation?
    private var hasReauthenticated = false

    init(
        authRepository: AuthRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        session: SessionSigningOut,
        appState: AppState
    ) {
        self.authRepository = authRepository
        self.userRepository = userRepository
        self.session = session
        self.appState = appState
    }

    var isWorking: Bool { phase == .working }

    func confirmDeletion(prediction: Prediction) async {
        await run {
            let provider = try await self.authRepository.signInProvider()
            if provider == .apple, self.appleRevocation == nil {
                return .needsReauthentication(.apple)
            }
            return try await self.submit(provider: provider, prediction: prediction)
        }
    }

    func reauthenticate(password: String, prediction: Prediction) async {
        await reauthenticateThenSubmit(prediction: prediction) {
            try await self.authRepository.reauthenticateWithPassword(password)
        }
    }

    func reauthenticateWithGoogle(presenting window: Any, prediction: Prediction) async {
        await reauthenticateThenSubmit(prediction: prediction) {
            try await self.authRepository.reauthenticateWithGoogle(presenting: window)
        }
    }

    func reauthenticateWithApple(
        idToken: Data, nonce: String, authorizationCode: String?, prediction: Prediction
    ) async {
        await reauthenticateThenSubmit(prediction: prediction) {
            try await self.authRepository.reauthenticateWithApple(idToken: idToken, nonce: nonce)
            self.appleRevocation = await self.revokeAppleTokenRetryingOnce(authorizationCode)
        }
    }

    func sendReauthenticationLink() async {
        guard case .needsReauthentication = phase else { return }
        do {
            try await authRepository.sendReauthenticationLink()
            PreferenceStore.setAccountDeletionReauthPending(true)
            reauthenticationLinkSent = true
            errorMessage = nil
        } catch {
            fail(with: error, message: Self.reauthenticationFailedMessage)
        }
    }

    /// The emailed link came back. The user confirms the deletion again; the link alone deletes nothing.
    func completeLinkReauthentication(url: URL) async {
        await run {
            do {
                try await self.authRepository.reauthenticateWithEmailLink(url.absoluteString)
            } catch {
                throw ReauthenticationFailed()
            }
            PreferenceStore.setAccountDeletionReauthPending(false)
            self.hasReauthenticated = true
            self.reauthenticationLinkSent = false
            self.reauthenticationConfirmed = true
            return .confirming
        }
    }

    func reauthenticationDidNotComplete() {
        errorMessage = Self.reauthenticationFailedMessage
    }

    // MARK: - Steps

    private func reauthenticateThenSubmit(
        prediction: Prediction,
        _ reauthenticate: @escaping @MainActor () async throws -> Void
    ) async {
        await run {
            do {
                try await reauthenticate()
            } catch {
                throw ReauthenticationFailed()
            }
            self.hasReauthenticated = true
            let provider = try await self.authRepository.signInProvider()
            return try await self.submit(provider: provider, prediction: prediction)
        }
    }

    private func submit(provider: AccountSignInProvider, prediction: Prediction) async throws -> DeletionPhase {
        // The server reads auth_time from the token, so it must see the one the re-login produced.
        _ = try await authRepository.validateCurrentSession()
        switch try await userRepository.requestAccountDeletion(appleRevocation: appleRevocation ?? .notApple) {
        case .reauthenticationRequired:
            if hasReauthenticated { throw ReauthenticationRefused() }
            return .needsReauthentication(provider)
        case .completed(let cases):
            await finish(.deleted, cases: cases, prediction: prediction)
        case .inProgress(let cases):
            await finish(.finishingSoon, cases: cases, prediction: prediction)
        }
        return .working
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
    private func finish(
        _ state: AccountDeletionNotice.State, cases: [AccountFamilyCase], prediction: Prediction
    ) async {
        let notice = AccountDeletionNotice(
            state: state,
            familyCases: cases,
            includesUnpredictedFamily: cases.contains { $0 != .formerMember && $0 != prediction.familyCase }
        )
        do {
            try await session.signOut(reason: .accountDeleted(notice))
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "signOutAfterDeletion"]))
            appState.accountDeletionNotice = notice
        }
        appState.pendingMagicLinkURL = nil
        appState.currentUserUID = nil
        appState.currentFlow = .login
    }

    private func run(_ work: @escaping @MainActor () async throws -> DeletionPhase) async {
        guard phase != .working else { return }
        let previous = phase
        phase = .working
        errorMessage = nil
        do {
            phase = try await work()
        } catch {
            phase = previous
            fail(with: error, message: Self.message(for: error))
        }
    }

    private func fail(with error: Error, message: String) {
        CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "deleteAccount"]))
        errorMessage = message
    }
}
