import SwiftUI

struct OnboardingFlowView: View {
    @Environment(AppState.self) private var appState
    @State private var onboardingState: OnboardingState
    @State private var isCreatingFamily = false
    @State private var joinError: String?
    @State private var codeResolvedInvite: Invite?
    let userRepository: UserRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let inviteToken: String?
    let inviteFamilyId: String?

    /// Effective invite: from Universal Link or code entry
    private var effectiveInviteToken: String? {
        inviteToken ?? codeResolvedInvite?.token
    }

    private var effectiveFamilyId: String? {
        inviteFamilyId ?? codeResolvedInvite?.familyId
    }

    init(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) {
        self.userRepository = userRepository
        self.familyRepository = familyRepository
        self.inviteToken = inviteToken
        self.inviteFamilyId = inviteFamilyId

        // Skip invite prompt if we already have an invite from Universal Link
        let initialStep: OnboardingState.OnboardingStep = inviteToken != nil
            ? .childCount : .invitePrompt
        let state = OnboardingState()
        state.step = initialStep
        _onboardingState = State(initialValue: state)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd"
        return f
    }()

    var body: some View {
        NavigationStack {
            Group {
                switch onboardingState.step {
                case .invitePrompt:
                    InvitePromptView(
                        onYes: { onboardingState.step = .inviteCodeEntry },
                        onNo: { onboardingState.step = .childCount }
                    )
                case .inviteCodeEntry:
                    InviteCodeEntryView(
                        familyRepository: familyRepository,
                        onResolved: { invite in
                            codeResolvedInvite = invite
                            onboardingState.step = .childCount
                        },
                        onBack: { onboardingState.step = .invitePrompt }
                    )
                case .childCount:
                    ChildCountView(state: onboardingState) {
                        if codeResolvedInvite != nil {
                            // Came from code entry — back to invite prompt
                            codeResolvedInvite = nil
                            onboardingState.step = .invitePrompt
                        } else {
                            // Universal Link invite or no invite — back to start
                            appState.currentFlow = .start
                        }
                    }
                case .childProfile:
                    ChildProfileView(state: onboardingState) {
                        onboardingState.step = .childCount
                    }
                case .todoSetSelection:
                    if effectiveInviteToken != nil {
                        // Invite flow: skip todo selection, go straight to join
                        Color.clear.onAppear { completeOnboarding() }
                    } else {
                        TodoSetSelectionView(state: onboardingState) {
                            onboardingState.step = .childProfile
                            onboardingState.currentChildIndex = max(0, onboardingState.currentChildIndex - 1)
                            if !onboardingState.children.isEmpty {
                                onboardingState.children.removeLast()
                            }
                        } onComplete: {
                            completeOnboarding()
                        }
                    }
                }
            }
        }
        .alert("Error", isPresented: Binding(
            get: { joinError != nil },
            set: { if !$0 { joinError = nil } }
        )) {
            Button("OK") { joinError = nil }
        } message: {
            Text(joinError ?? "")
        }
    }

    // swiftlint:disable:next function_body_length
    private func completeOnboarding() {
        guard !isCreatingFamily else { return }
        guard let uid = appState.currentUserUID else { return }
        isCreatingFamily = true

        let childInputs = onboardingState.children.map { child in
            ChildInput(
                name: child.name,
                gender: child.gender.rawValue,
                birthDate: Self.dateFormatter.date(from: child.birthday) ?? Date()
            )
        }

        Task {
            do {
                if let token = effectiveInviteToken, let familyId = effectiveFamilyId {
                    try await familyRepository.joinFamily(
                        familyId: familyId,
                        userId: uid,
                        inviteToken: token,
                        children: childInputs
                    )
                } else {
                    _ = try await familyRepository.createFamily(
                        userId: uid,
                        memberName: "",
                        gender: "",
                        birthDate: nil,
                        children: childInputs
                    )
                }
                try await userRepository.setOnboarded(uid: uid)
                appState.currentFlow = .tutorial
            } catch let error as InviteError {
                isCreatingFamily = false
                switch error {
                case .inviteExpired: joinError = "This invite has expired."
                case .inviteAlreadyUsed: joinError = "This invite has already been used."
                case .inviteNotFound: joinError = "Invite not found."
                case .alreadyInFamily: joinError = "You are already in a family."
                case .familyNotFound: joinError = "Family not found."
                }
            } catch {
                isCreatingFamily = false
                let action = effectiveInviteToken != nil ? "joinFamily" : "createFamily"
                CrashLogger.recordError(error, context: ["action": action])
            }
        }
    }
}
