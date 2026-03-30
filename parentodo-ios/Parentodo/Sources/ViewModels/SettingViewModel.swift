import Foundation
import Observation

@Observable @MainActor
final class SettingViewModel {
    private let authRepository: AuthRepositoryProtocol
    private let appState: AppState
    private var userRepository: UserRepositoryProtocol?
    private var familyRepository: FamilyRepositoryProtocol?

    var showLogoutConfirmation = false
    var logoutError: String?
    var isLoggingOut = false

    // MARK: - Invite State

    var isCreatingInvite = false
    var inviteURL: String?
    var inviteError: String?

    init(authRepository: AuthRepositoryProtocol, appState: AppState) {
        self.authRepository = authRepository
        self.appState = appState
    }

    /// Attach repositories needed for invite creation (called after init)
    func configureInvite(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol
    ) {
        self.userRepository = userRepository
        self.familyRepository = familyRepository
    }

    func performLogout() async {
        guard !isLoggingOut else { return }
        isLoggingOut = true
        defer { isLoggingOut = false }

        do {
            try authRepository.signOut()
            appState.pendingMagicLinkURL = nil
            appState.currentUserUID = nil
            appState.currentFlow = .login
        } catch {
            logoutError = error.localizedDescription
        }
    }

    // MARK: - Invite

    func createAndShareInvite() {
        guard !isCreatingInvite,
              let uid = appState.currentUserUID,
              let userRepo = userRepository,
              let familyRepo = familyRepository else { return }
        isCreatingInvite = true
        Task {
            do {
                guard let familyId = try await userRepo.fetchFamilyId(
                    uid: uid
                ) else {
                    inviteError = "No family found. Complete onboarding first."
                    isCreatingInvite = false
                    return
                }
                let result = try await familyRepo.createInvite(
                    familyId: familyId,
                    userId: uid
                )
                let base = ParentodoApp.inviteBaseURL
                    + ParentodoApp.invitePath
                inviteURL = "\(base)\(result.token)?c=\(result.shortCode)"
            } catch {
                inviteError = "Failed to create invite. Please try again."
                CrashLogger.recordError(
                    error, context: ["action": "createInvite"]
                )
            }
            isCreatingInvite = false
        }
    }
}
