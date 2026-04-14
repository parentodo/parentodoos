import Foundation
import Observation

@Observable @MainActor
final class OnboardingFlowViewModel {
    private let userRepository: UserRepositoryProtocol
    let familyRepo: FamilyRepositoryProtocol
    private let familyDataStore: FamilyDataStore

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
        CrashLogger.debugLog("[Onboarding] completeOnboarding start uid=\(uid) isCreatingFamily=\(isCreatingFamily) childCount=\(onboardingState.children.count)")
        guard !isCreatingFamily else {
            CrashLogger.debugLog("[Onboarding] completeOnboarding blocked: isCreatingFamily already true")
            return
        }
        isCreatingFamily = true

        let childInputs = buildChildInputs(from: onboardingState)
        CrashLogger.debugLog("[Onboarding] built \(childInputs.count) childInputs; invoking submitFamily")

        Task {
            do {
                let familyResult = try await submitFamily(uid: uid, childInputs: childInputs)
                CrashLogger.debugLog("[Onboarding] submitFamily OK familyId=\(familyResult.familyId) childMembers=\(familyResult.childMemberIds.count)")

                // Create todos from selected guides
                // Set familyId on the store so createFromGuide can write to the right family.
                familyDataStore.familyId = familyResult.familyId
                if !familyResult.childMemberIds.isEmpty {
                    try await createTodosFromSelectedGuides(
                        childMemberIds: familyResult.childMemberIds,
                        selectedSetIds: onboardingState.selectedGuides,
                        children: onboardingState.children,
                        childInputs: childInputs
                    )
                }

                try await userRepository.setOnboarded(uid: uid)
                onSuccess()
            } catch let error as InviteError {
                CrashLogger.debugLog("[Onboarding] completeOnboarding InviteError: \(error)")
                isCreatingFamily = false
                joinError = errorMessage(for: error)
            } catch {
                CrashLogger.debugLog("[Onboarding] completeOnboarding error: \(error)")
                isCreatingFamily = false
                let action = effectiveInviteToken != nil
                    ? "joinFamily" : "createFamily"
                joinError = "Could not \(action): \(error.localizedDescription)"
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
                ) ?? Date(),
                isBorn: child.isBorn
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

    /// Returns FamilyCreationResult on create, or constructs one for join.
    private func submitFamily(
        uid: String,
        childInputs: [ChildInput]
    ) async throws -> FamilyCreationResult {
        if let token = effectiveInviteToken,
           let familyId = effectiveFamilyId {
            try await familyRepo.joinFamily(
                familyId: familyId,
                userId: uid,
                inviteToken: token,
                children: childInputs
            )
            // joinFamily doesn't return child IDs — skip todo creation for invited users
            return FamilyCreationResult(familyId: familyId, childMemberIds: [])
        } else {
            return try await familyRepo.createFamily(
                userId: uid,
                memberName: "",
                gender: "",
                birthDate: nil,
                children: childInputs
            )
        }
    }

    /// Create todos for each selected guide × matching child.
    /// Routes through FamilyDataStore so todos.didSet → reschedule chain fires.
    /// Auto-assigns guides by anchor type:
    /// - due_date → pregnant children
    /// - birth_date/school_entry_date → born children
    private func createTodosFromSelectedGuides(
        childMemberIds: [String],
        selectedSetIds: Set<String>,
        children: [Child],
        childInputs: [ChildInput]
    ) async throws {
        let allGuides = GuideLoader.loadAll()
        let selectedGuides = allGuides.filter { selectedSetIds.contains($0.id) }

        for guide in selectedGuides {
            for (index, child) in children.enumerated() {
                guard index < childInputs.count,
                      index < childMemberIds.count else { continue }
                let input = childInputs[index]
                let memberId = childMemberIds[index]

                // Match template anchor type to child status
                let matches: Bool
                switch guide.anchorType {
                case .dueDate:
                    matches = !child.isBorn
                case .birthDate, .schoolEntryDate:
                    matches = child.isBorn
                }

                guard matches else { continue }

                let anchorDate = ScheduleResolver.resolveAnchorDate(
                    anchorType: guide.anchorType,
                    birthDate: input.birthDate,
                    isBorn: input.isBorn,
                    schoolSystem: guide.schoolSystem
                )

                try await familyDataStore.createFromGuide(
                    guide: guide,
                    memberId: memberId,
                    anchorDate: anchorDate
                )
            }
        }
    }
}
