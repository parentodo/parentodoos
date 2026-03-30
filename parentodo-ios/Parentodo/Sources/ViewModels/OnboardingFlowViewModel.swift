import Foundation
import Observation

@Observable @MainActor
final class OnboardingFlowViewModel {
    private let userRepository: UserRepositoryProtocol
    let familyRepo: FamilyRepositoryProtocol

    var isCreatingFamily = false
    var joinError: String?
    var codeResolvedInvite: Invite?

    /// Invite token from Universal Link (set at init)
    let inviteToken: String?
    /// Family ID from Universal Link (set at init)
    let inviteFamilyId: String?

    init(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) {
        self.userRepository = userRepository
        self.familyRepo = familyRepository
        self.inviteToken = inviteToken
        self.inviteFamilyId = inviteFamilyId
    }

    // MARK: - Computed Properties

    /// Effective invite: from Universal Link or code entry
    var effectiveInviteToken: String? {
        inviteToken ?? codeResolvedInvite?.token
    }

    var effectiveFamilyId: String? {
        inviteFamilyId ?? codeResolvedInvite?.familyId
    }

    // MARK: - Date Formatting

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy/MM/dd"
        return formatter
    }()

    // MARK: - Onboarding Actions

    func completeOnboarding(
        uid: String,
        onboardingState: OnboardingState,
        onSuccess: @escaping () -> Void,
        onCrash: @escaping (Error, String) -> Void
    ) {
        guard !isCreatingFamily else { return }
        isCreatingFamily = true

        let childInputs = buildChildInputs(from: onboardingState)

        Task {
            do {
                try await submitFamily(uid: uid, childInputs: childInputs)
                try await userRepository.setOnboarded(uid: uid)
                onSuccess()
            } catch let error as InviteError {
                isCreatingFamily = false
                joinError = errorMessage(for: error)
            } catch {
                isCreatingFamily = false
                let action = effectiveInviteToken != nil
                    ? "joinFamily" : "createFamily"
                onCrash(error, action)
            }
        }
    }

    func buildChildInputs(from state: OnboardingState) -> [ChildInput] {
        state.children.map { child in
            ChildInput(
                name: child.name,
                gender: child.gender.rawValue,
                birthDate: Self.dateFormatter.date(
                    from: child.birthday
                ) ?? Date()
            )
        }
    }

    func errorMessage(for error: InviteError) -> String {
        switch error {
        case .inviteExpired:
            return "This invite has expired."
        case .inviteAlreadyUsed:
            return "This invite has already been used."
        case .inviteNotFound:
            return "Invite not found."
        case .alreadyInFamily:
            return "You are already in a family."
        case .familyNotFound:
            return "Family not found."
        }
    }

    // MARK: - Private

    private func submitFamily(
        uid: String,
        childInputs: [ChildInput]
    ) async throws {
        if let token = effectiveInviteToken,
           let familyId = effectiveFamilyId {
            try await familyRepo.joinFamily(
                familyId: familyId,
                userId: uid,
                inviteToken: token,
                children: childInputs
            )
        } else {
            _ = try await familyRepo.createFamily(
                userId: uid,
                memberName: "",
                gender: "",
                birthDate: nil,
                children: childInputs
            )
        }
    }
}
