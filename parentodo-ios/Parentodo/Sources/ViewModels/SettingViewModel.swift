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
            logoutError = AppStrings.localized(
                "settings.leave.unavailable",
                defaultValue: "Family information could not be loaded. Try again shortly."
            )
            return
        }
        do {
            guard let familyID = try await userRepository.fetchFamilyId(uid: uid),
                  !familyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                logoutError = AppStrings.localized(
                    "settings.leave.unavailable",
                    defaultValue: "Family information was not found. Set up a family first."
                )
                return
            }
            confirmedFamilyID = familyID
            confirmedLeaveMemberID = memberID
            confirmationAction = .leaveFamily
            showLogoutConfirmation = true
        } catch {
            logoutError = AppStrings.localized(
                "settings.leave.unavailable",
                defaultValue: "Family information could not be loaded. Try again shortly."
            )
            CrashLogger.recordError(error, context: ["action": "leaveConfirmation"])
        }
    }

    func guidePresentationRows(
        records: [GuideRecord],
        availableGuides: [Guide],
        membersById: [String: FamilyMemberInfo]
    ) -> [GuidePresentationRow] {
        records.filter { $0.unsubscribedAt == nil }.map { record in
            let guide = availableGuides.first { $0.id == record.sourceGuideId }
            if guide == nil {
                CrashLogger.debugLog(
                    "[SettingViewModel] missing Guide metadata: \(record.sourceGuideId)"
                )
            }
            return GuidePresentationRow(
                id: record.id,
                record: record,
                icon: guide?.icon ?? "📌",
                title: guide?.displayTitle ?? AppStrings.localized(
                    "settings.guide.unavailable",
                    defaultValue: "Unavailable Guide"
                ),
                subjectSummary: guideSubjectSummary(record, membersById: membersById),
                hasPendingUpgrade: record.pendingUpgradeTo != nil
            )
        }
    }


    var confirmationTitle: String {
        switch confirmationAction {
        case .logout: return AppStrings.localized("settings.logout.title", defaultValue: "로그아웃")
        case .leaveFamily: return AppStrings.localized("settings.member.leave", defaultValue: "가족 나가기")
        }
    }

    var confirmationMessage: String {
        switch confirmationAction {
        case .logout:
            return AppStrings.localized(
                "settings.logout.confirm_message",
                defaultValue: "Are you sure you want to log out?"
            )
        case .leaveFamily:
            return String(
                format: AppStrings.localized(
                    "settings.leave.confirm_pending",
                    defaultValue: "Leaving removes access to this family and its data. %@ Continue?"
                ),
                ""
            )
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
            appState.pendingMagicLinkURL = nil
            appState.currentUserUID = nil
            appState.currentFlow = .login
        } catch {
            logoutError = AppStrings.localized(
                "settings.logout.failed",
                defaultValue: "Logout could not be completed. Try again."
            )
            CrashLogger.recordError(error, context: ["action": "logout"])
        }
    }

    func performLeave() async {
        guard !isLoggingOut else { return }
        guard let familyID = confirmedFamilyID,
              !familyID.isEmpty,
              let memberID = confirmedLeaveMemberID,
              let uid = appState.currentUserUID,
              let familyRepository else {
            logoutError = AppStrings.localized(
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
            logoutError = AppStrings.localized(
                "settings.leave.failed",
                defaultValue: "Leaving the family failed. Try again."
            )
            eventEvidence.append("leave.remoteDeparture.failed")
            CrashLogger.recordError(error, context: ["action": "leaveFamily"])
        }
    }

    func createAndShareInvite() {
        guard !isCreatingInvite else { return }
        guard let uid = appState.currentUserUID, let userRepo = userRepository, let familyRepo = familyRepository else {
            inviteError = AppStrings.localized(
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
                    inviteError = AppStrings.localized(
                        "settings.invite.family_missing",
                        defaultValue: "Family was not found. Set up a family first."
                    )
                    return
                }
                let result = try await familyRepo.createInvite(familyId: familyId, userId: uid)
                inviteURL = "\(ParentodoApp.inviteBaseURL)\(ParentodoApp.invitePath)\(result.token)?c=\(result.shortCode)"
            } catch {
                inviteError = AppStrings.localized(
                    "settings.invite.failed",
                    defaultValue: "The invite link could not be created. Try again."
                )
                CrashLogger.recordError(error, context: ["action": "createInvite"])
            }
        }
    }

    private func guideSubjectSummary(_ record: GuideRecord, membersById: [String: FamilyMemberInfo]) -> String {
        let names = record.guideSubscriptions.compactMap { $0.subjectMemberId.flatMap { membersById[$0]?.name } }
        let subject = names.isEmpty ? AppStrings.localized("settings.family.title", defaultValue: "Family") : names.joined(separator: ", ")
        guard let pending = record.pendingUpgradeTo else { return subject }
        return String(format: AppStrings.localized("settings.guide.upgrade_available", defaultValue: "%@ · upgrade v%d available"), subject, pending)
    }
}
