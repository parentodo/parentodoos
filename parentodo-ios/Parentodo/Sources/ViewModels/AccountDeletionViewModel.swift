import Foundation
import Observation

/// Settings > Account > Delete Account: what the screen shows while AccountDeletionService does the work.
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

    private(set) var phase: DeletionPhase = .confirming
    private(set) var errorMessage: String?
    private(set) var reauthenticationLinkSent = false
    private(set) var reauthenticationConfirmed = false

    let service: AccountDeletionService
    private let appState: AppState

    init(service: AccountDeletionService, appState: AppState) {
        self.service = service
        self.appState = appState
    }

    var isWorking: Bool { phase == .working }

    func confirmDeletion(prediction: Prediction) async {
        await run { try await self.service.requestDeletion(predicted: prediction.familyCase) }
    }

    func reauthenticate(password: String, prediction: Prediction) async {
        await reauthenticateThenSubmit(.password(password), prediction: prediction)
    }

    func reauthenticateWithGoogle(presenting window: Any, prediction: Prediction) async {
        await reauthenticateThenSubmit(.google(presenting: window), prediction: prediction)
    }

    func reauthenticateWithApple(
        idToken: Data, nonce: String, authorizationCode: String?, prediction: Prediction
    ) async {
        await reauthenticateThenSubmit(
            .apple(idToken: idToken, nonce: nonce, authorizationCode: authorizationCode), prediction: prediction
        )
    }

    func sendReauthenticationLink() async {
        guard case .needsReauthentication = phase else { return }
        do {
            try await service.sendReauthenticationLink()
            reauthenticationLinkSent = true
            errorMessage = nil
        } catch {
            fail(with: error, message: Self.reauthenticationFailedMessage)
        }
    }

    /// The emailed link came back. The user confirms the deletion again; the link alone deletes nothing.
    func completeLinkReauthentication(url: URL) async {
        await runPhase {
            try await self.service.completeLinkReauthentication(url)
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
        _ reauthentication: AccountDeletionService.Reauthentication, prediction: Prediction
    ) async {
        await run {
            try await self.service.reauthenticateAndDelete(reauthentication, predicted: prediction.familyCase)
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> AccountDeletionService.Outcome) async {
        await runPhase { try await self.phase(after: work()) }
    }

    private func phase(after outcome: AccountDeletionService.Outcome) -> DeletionPhase {
        switch outcome {
        case .needsReauthentication(let provider):
            return .needsReauthentication(provider)
        case .deleted(let unshownNotice):
            if let unshownNotice { appState.accountDeletionNotice = unshownNotice }
            appState.pendingMagicLinkURL = nil
            appState.currentUserUID = nil
            appState.currentFlow = .login
            return .working
        }
    }

    private func runPhase(_ work: @escaping @MainActor () async throws -> DeletionPhase) async {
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
