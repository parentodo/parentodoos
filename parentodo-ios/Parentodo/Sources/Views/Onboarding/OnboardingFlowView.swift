import SwiftUI

struct OnboardingFlowView: View {
    @Environment(AppState.self) private var appState
    @State private var onboardingState = OnboardingState()
    @State private var isCreatingFamily = false
    @State private var joinError: String?
    let userRepository: UserRepositoryProtocol
    let familyRepository: FamilyRepositoryProtocol
    let inviteToken: String?
    let inviteFamilyId: String?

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
                case .childCount:
                    ChildCountView(state: onboardingState) {
                        appState.currentFlow = .start
                    }
                case .childProfile:
                    ChildProfileView(state: onboardingState) {
                        onboardingState.step = .childCount
                    }
                case .todoSetSelection:
                    if inviteToken != nil {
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
                if let token = inviteToken, let familyId = inviteFamilyId {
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
                CrashLogger.recordError(error, context: ["action": inviteToken != nil ? "joinFamily" : "createFamily"])
            }
        }
    }
}
