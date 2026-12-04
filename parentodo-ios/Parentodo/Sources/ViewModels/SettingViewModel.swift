import Foundation
import Observation

@Observable @MainActor
final class SettingViewModel {
    private let session: SessionSigningOut
    private let store: FamilyDataStore
    private let appState: AppState
    private var confirmedLeaveMemberID: String?
    enum DestructiveAction: Equatable { case logout, leaveFamily }

    var showLogoutConfirmation = false
    var confirmationAction: DestructiveAction = .logout
    var logoutError: String?
    var isLoggingOut = false
    /// Ordered evidence for destructive-action sequencing; useful for diagnostics and tests.
    private(set) var eventEvidence: [String] = []
    var isCreatingInvite = false
    var inviteURL: String?
    var inviteError: String?

    init(session: SessionSigningOut, store: FamilyDataStore, appState: AppState) {
        self.session = session
        self.store = store
        self.appState = appState
    }

    func requestLogoutConfirmation() async {
        guard !isLoggingOut else { return }
        logoutError = nil
        confirmedLeaveMemberID = nil
        confirmationAction = .logout
        showLogoutConfirmation = true
    }

    func requestLeaveConfirmation(memberID: String) async {
        guard !isLoggingOut else { return }
        logoutError = nil
        guard appState.currentUserUID != nil else {
            logoutError = AppStrings.settings(
                "settings.leave.unavailable",
                defaultValue: "Family information could not be loaded. Try again shortly."
            )
            return
        }
        guard (try? store.requireFamilyId()) != nil else {
            logoutError = AppStrings.settings(
                "settings.pending.family_missing",
                defaultValue: "Family information was not found. Set up a family first."
            )
            return
        }
        confirmedLeaveMemberID = memberID
        confirmationAction = .leaveFamily
        showLogoutConfirmation = true
    }

    func performLogout() async {
        guard !isLoggingOut else { return }
        isLoggingOut = true
        eventEvidence = []
        defer { isLoggingOut = false }
        do {
            eventEvidence.append("logout.auth.signOut.started")
            try await session.signOut(reason: .userRequested)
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
        guard let memberID = confirmedLeaveMemberID,
              let uid = appState.currentUserUID,
              (try? store.requireFamilyId()) != nil else {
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
            try await store.departParent(memberId: memberID, userId: uid)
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
        do {
            try await store.correctMemberBirthDate(memberId: member.id, birthDate: date)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func createAndShareInvite() {
        guard !isCreatingInvite else { return }
        guard let uid = appState.currentUserUID else {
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
                inviteURL = try await store.createInvite(userId: uid).url
            } catch FamilyDataStoreLifecycleError.familyUnavailable {
                inviteError = AppStrings.settings(
                    "settings.invite.family_missing",
                    defaultValue: "Family was not found. Set up a family first."
                )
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
