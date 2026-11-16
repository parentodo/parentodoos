import Foundation
import Observation

@Observable @MainActor
final class SettingViewModel {
    private let authRepository: AuthRepositoryProtocol
    private let appState: AppState
    private var userRepository: UserRepositoryProtocol?
    private var familyRepository: FamilyRepositoryProtocol?
    private var confirmedFamilyID: String?
    private var confirmedLeaveMemberID: String?
    enum DestructiveAction: Equatable { case logout, leaveFamily }

    struct GuidePresentationRow: Identifiable {
        let id: String
        let record: GuideRecord
        let icon: String
        let title: String
        let subjectSummary: String
        let hasPendingUpgrade: Bool
    }

    var showLogoutConfirmation = false
    var confirmationAction: DestructiveAction = .logout
    var logoutError: String?
    var isLoggingOut = false
    /// Ordered evidence for destructive-action sequencing; useful for diagnostics and tests.
    private(set) var eventEvidence: [String] = []
    var isCreatingInvite = false
    var inviteURL: String?
    var inviteError: String?

    init(authRepository: AuthRepositoryProtocol, appState: AppState) {
        self.authRepository = authRepository
        self.appState = appState
    }

    init(
        authRepository: AuthRepositoryProtocol,
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        appState: AppState
    ) {
        self.authRepository = authRepository
        self.userRepository = userRepository
        self.familyRepository = familyRepository
        self.appState = appState
    }

    func configureInvite(userRepository: UserRepositoryProtocol, familyRepository: FamilyRepositoryProtocol) {
        self.userRepository = userRepository
        self.familyRepository = familyRepository
    }

    func requestLogoutConfirmation() async {
        guard !isLoggingOut else { return }
        logoutError = nil
        confirmedFamilyID = nil
        confirmedLeaveMemberID = nil
        confirmationAction = .logout
        showLogoutConfirmation = true
    }

    func requestLeaveConfirmation(memberID: String) async {
        guard !isLoggingOut else { return }
        logoutError = nil
        guard let uid = appState.currentUserUID, let userRepository else {
            logoutError = AppStrings.settings(
                "settings.leave.unavailable",
                defaultValue: "Family information could not be loaded. Try again shortly."
            )
            return
        }
        do {
            guard let familyID = try await userRepository.fetchFamilyId(uid: uid),
                  !familyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                logoutError = AppStrings.settings(
                    "settings.pending.family_missing",
                    defaultValue: "Family information was not found. Set up a family first."
                )
                return
            }
            confirmedFamilyID = familyID
            confirmedLeaveMemberID = memberID
            confirmationAction = .leaveFamily
            showLogoutConfirmation = true
        } catch {
            logoutError = AppStrings.settings(
                "settings.leave.unavailable",
                defaultValue: "Family information could not be loaded. Try again shortly."
            )
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "leaveConfirmation"]))
        }
    }

    func performLogout() async {
        guard !isLoggingOut else { return }
        isLoggingOut = true
        eventEvidence = []
        defer { isLoggingOut = false }
        do {
            eventEvidence.append("logout.auth.signOut.started")
            try authRepository.signOut()
            eventEvidence.append("logout.auth.signOut.committed")
            LoginViewModel.clearPersistedPendingEmail()
            appState.pendingMagicLinkURL = nil
            appState.currentUserUID = nil
            appState.currentFlow = .login
        } catch {
            logoutError = AppStrings.settings(
                "settings.logout.failed",
                defaultValue: "Logout could not be completed. Try again."
            )
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "logout"]))
        }
    }

    func performLeave() async {
        guard !isLoggingOut else { return }
        guard let familyID = confirmedFamilyID,
              !familyID.isEmpty,
              let memberID = confirmedLeaveMemberID,
              let uid = appState.currentUserUID,
              let familyRepository else {
            logoutError = AppStrings.settings(
                "settings.leave.unavailable",
                defaultValue: "Family information could not be loaded. Try again shortly."
            )
            return
        }
        isLoggingOut = true
        eventEvidence = []
        defer { isLoggingOut = false }
        do {
            eventEvidence.append("leave.remoteDeparture.started")
            try await familyRepository.departParent(familyId: familyID, memberId: memberID, userId: uid)
            eventEvidence.append("leave.remoteDeparture.committed")
            appState.pendingMagicLinkURL = nil
            appState.currentFlow = .onboarding
        } catch {
            logoutError = AppStrings.settings(
                "settings.leave.failed",
                defaultValue: "Leaving the family failed. Try again."
            )
            eventEvidence.append("leave.remoteDeparture.failed")
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "leaveFamily"]))
        }
    }

    func updateBirthDate(member: FamilyMemberInfo, to date: Date) async -> String? {
        guard let uid = appState.currentUserUID,
              let familyRepository,
              let userRepository else {
            return FamilyDataStoreLifecycleError.familyUnavailable.localizedDescription
        }
        do {
            guard let familyID = try await userRepository.fetchFamilyId(uid: uid),
                  !familyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return FamilyDataStoreLifecycleError.familyUnavailable.localizedDescription
            }
            try await familyRepository.updateMemberBirthDate(
                familyId: familyID,
                memberId: member.id,
                birthDate: date,
                anchors: member.anchors
            )
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func createAndShareInvite() {
        guard !isCreatingInvite else { return }
        guard let uid = appState.currentUserUID,
              let userRepo = userRepository,
              let familyRepo = familyRepository else {
            inviteError = AppStrings.settings(
                "settings.invite.unavailable",
                defaultValue: "Invites are unavailable. Check the family setup."
            )
            return
        }
        isCreatingInvite = true
        inviteError = nil
        Task {
            defer { isCreatingInvite = false }
            do {
                guard let familyId = try await userRepo.fetchFamilyId(uid: uid),
                      !familyId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    inviteError = AppStrings.settings(
                        "settings.invite.family_missing",
                        defaultValue: "Family was not found. Set up a family first."
                    )
                    return
                }
                let result = try await familyRepo.createInvite(familyId: familyId, userId: uid)
                let invitationPath = "\(ParentodoApp.inviteBaseURL)\(ParentodoApp.invitePath)"
                inviteURL = "\(invitationPath)\(result.token)?c=\(result.shortCode)"
            } catch {
                inviteError = AppStrings.settings(
                    "settings.invite.failed",
                    defaultValue: "The invite link could not be created. Try again."
                )
                CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "createInvite"]))
            }
        }
    }

}
