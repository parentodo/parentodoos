import Foundation
import Observation

@Observable @MainActor
final class OnboardingFlowViewModel {
    private let userRepository: UserRepositoryProtocol
    let familyRepo: FamilyRepositoryProtocol
    private let familyDataStore: FamilyDataStore

    var isCreatingFamily = false
    var joinError: String?
    /// False when repeating the same onboarding submit cannot succeed.
    var joinErrorIsRetryable = true
    var codeResolvedInvite: Invite?
    var parentName = ""

    /// Invite token from Universal Link.
    var inviteToken: String?
    /// Family ID from Universal Link.
    var inviteFamilyId: String?

    init(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        familyDataStore: FamilyDataStore,
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) {
        self.userRepository = userRepository
        self.familyRepo = familyRepository
        self.familyDataStore = familyDataStore
        self.inviteToken = inviteToken
        self.inviteFamilyId = inviteFamilyId
    }

    func updateInvite(token: String?, familyId: String?) {
        inviteToken = token
        inviteFamilyId = familyId
    }

    // MARK: - Computed Properties

    /// Effective invite: from Universal Link or code entry
    var effectiveInviteToken: String? {
        inviteToken ?? codeResolvedInvite?.token
    }

    var effectiveFamilyId: String? {
        inviteFamilyId ?? codeResolvedInvite?.familyId
    }

    // MARK: - Onboarding Actions

    @discardableResult
    func completeOnboarding(
        uid: String,
        onboardingState: OnboardingState,
        onSuccess: @escaping () -> Void,
        onCrash: @escaping (Error, String) -> Void
    ) -> Task<Void, Never>? {
        guard !isCreatingFamily else { return nil }
        isCreatingFamily = true
        joinError = nil
        joinErrorIsRetryable = true

        let childInputs = buildChildInputs(from: onboardingState)

        let task = Task {
            do {
                let familyResult = try await submitFamily(uid: uid, childInputs: childInputs)

                // Create todos from selected guides
                // Prepare the actor context before createFromGuide resolves the signed-in
                // user's active parent member.
                try await familyDataStore.prepareFamilyContext(
                    familyId: familyResult.familyId,
                    uid: uid
                )
                if !familyResult.childMemberIds.isEmpty {
                    try await addGuidesForOnboarding(
                        childMemberIds: familyResult.childMemberIds,
                        childInputs: childInputs,
                        selectedGuideIDs: onboardingState.selectedGuideIDs
                    )
                }

                try await userRepository.setOnboarded(uid: uid)
                isCreatingFamily = false
                onSuccess()
            } catch InviteError.alreadyInFamily {
                // A second device can submit join after the server already linked this
                // account to a family; retrying the invite cannot succeed.
                await resumeExistingFamily(uid: uid, onSuccess: onSuccess, onCrash: onCrash)
            } catch let error as InviteError {
                isCreatingFamily = false
                joinError = errorMessage(for: error)
            } catch {
                isCreatingFamily = false
                let action = effectiveInviteToken != nil
                    ? "joinFamily" : "createFamily"
                joinError = AppStrings.onboarding(
                    "onboarding.error.generic",
                    defaultValue: "We couldn't finish setup. Check your connection and try again."
                )
                onCrash(error, action)
            }
        }
        return task
    }

    func buildChildInputs(from state: OnboardingState, calendar: Calendar = .current) -> [ChildInput] {
        let birthdayFormatter = DateFormatter()
        birthdayFormatter.calendar = Calendar.gregorian(matching: calendar)
        birthdayFormatter.locale = Locale(identifier: "en_US_POSIX")
        birthdayFormatter.timeZone = calendar.timeZone
        birthdayFormatter.dateFormat = "yyyy/MM/dd"
        return state.children.map { child in
            ChildInput(
                name: child.name,
                gender: child.gender.rawValue,
                birthDate: birthdayFormatter.date(from: child.birthday) ?? Date(),
                isBorn: child.isBorn
            )
        }
    }

    func errorMessage(for error: InviteError) -> String {
        switch error {
        case .inviteExpired:
            return AppStrings.onboarding("onboarding.error.invite_expired", defaultValue: "This invite has expired.")
        case .inviteAlreadyUsed:
            return AppStrings.onboarding(
                "onboarding.error.invite_used",
                defaultValue: "This invite has already been used."
            )
        case .inviteNotFound:
            return AppStrings.onboarding(
                "onboarding.error.invite_not_found",
                defaultValue: "We couldn't find that invite. Check the code and try again."
            )
        case .alreadyInFamily:
            return AppStrings.onboarding(
                "onboarding.error.already_in_family",
                defaultValue: "You are already in a family."
            )
        case .familyNotFound:
            return AppStrings.onboarding(
                "onboarding.error.family_not_found",
                defaultValue: "We couldn't find that family. Check the invite and try again."
            )
        }
    }

    // MARK: - Private

    /// Returns FamilyCreationResult on create, or constructs one for join.
    private func submitFamily(
        uid: String,
        childInputs: [ChildInput]
    ) async throws -> FamilyCreationResult {
        if let token = effectiveInviteToken,
           let familyId = effectiveFamilyId {
            let joinResult = try await familyRepo.joinFamily(
                familyId: familyId,
                userId: uid,
                inviteToken: token,
                children: childInputs
            )
            return FamilyCreationResult(
                familyId: joinResult.familyId,
                childMemberIds: joinResult.childMemberIds
            )
        } else {
            return try await familyRepo.createFamily(
                userId: uid,
                memberName: parentName.trimmingCharacters(in: .whitespacesAndNewlines),
                gender: "",
                birthDate: nil,
                children: childInputs
            )
        }
    }

    /// The Guide matching and anchor resolution live in `GuideService.addForOnboarding`.
    private func addGuidesForOnboarding(
        childMemberIds: [String],
        childInputs: [ChildInput],
        selectedGuideIDs: Set<String>
    ) async throws {
        let registeredChildren = zip(childMemberIds, childInputs).map { memberId, input in
            RegisteredChild(memberId: memberId, birthDate: input.birthDate, isBorn: input.isBorn)
        }
        _ = try await familyDataStore.guides?.addForOnboarding(
            selectedGuideIDs,
            children: registeredChildren
        )
    }
}

private extension OnboardingFlowViewModel {
    func resumeExistingFamily(
        uid: String,
        onSuccess: @escaping () -> Void,
        onCrash: @escaping (Error, String) -> Void
    ) async {
        do {
            guard let familyId = try await userRepository.fetchFamilyId(uid: uid) else {
                isCreatingFamily = false
                joinError = errorMessage(for: .alreadyInFamily)
                joinErrorIsRetryable = false
                return
            }
            try await familyDataStore.prepareFamilyContext(familyId: familyId, uid: uid)
            try await userRepository.setOnboarded(uid: uid)
            isCreatingFamily = false
            onSuccess()
        } catch {
            isCreatingFamily = false
            joinError = AppStrings.onboarding(
                "onboarding.error.generic",
                defaultValue: "We couldn't finish setup. Check your connection and try again."
            )
            onCrash(error, "reopenExistingFamily")
        }
    }
}
