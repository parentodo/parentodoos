import SwiftUI

struct OnboardingFlowView: View {
    @Environment(AppState.self) private var appState
    @State private var onboardingState: OnboardingState
    @State private var viewModel: OnboardingFlowViewModel

    init(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        familyDataStore: FamilyDataStore,
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) {
        let vm = OnboardingFlowViewModel(
            userRepository: userRepository,
            familyRepository: familyRepository,
            familyDataStore: familyDataStore,
            inviteToken: inviteToken,
            inviteFamilyId: inviteFamilyId
        )
        _viewModel = State(initialValue: vm)

        // Skip invite prompt if we already have an invite from Universal Link
        let initialStep: OnboardingState.OnboardingStep = inviteToken != nil
            ? .childCount : .invitePrompt
        let state = OnboardingState()
        state.step = initialStep
        _onboardingState = State(initialValue: state)
    }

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
                        familyRepository: viewModel.familyRepo,
                        onResolved: { invite in
                            viewModel.codeResolvedInvite = invite
                            onboardingState.step = .childCount
                        },
                        onBack: { onboardingState.step = .invitePrompt }
                    )
                case .childCount:
                    ChildCountView(state: onboardingState) {
                        if viewModel.codeResolvedInvite != nil {
                            viewModel.codeResolvedInvite = nil
                            onboardingState.step = .invitePrompt
                        } else {
                            appState.currentFlow = .start
                        }
                    }
                case .childProfile:
                    ChildProfileView(state: onboardingState) {
                        onboardingState.step = .childCount
                    }
                case .guideSelection:
                    if viewModel.effectiveInviteToken != nil {
                        Color.clear.onAppear { triggerCompleteOnboarding() }
                    } else {
                        GuideSelectionView(state: onboardingState) {
                            onboardingState.step = .childProfile
                            onboardingState.currentChildIndex = max(
                                0, onboardingState.currentChildIndex - 1
                            )
                            if !onboardingState.children.isEmpty {
                                onboardingState.children.removeLast()
                            }
                        } onComplete: {
                            triggerCompleteOnboarding()
                        }
                    }
                }
            }
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.joinError != nil },
            set: { if !$0 { viewModel.joinError = nil } }
        )) {
            Button("OK") { viewModel.joinError = nil }
        } message: {
            Text(viewModel.joinError ?? "")
        }
    }

    private func triggerCompleteOnboarding() {
        CrashLogger.debugLog("[Onboarding] Next tapped; uid=\(appState.currentUserUID ?? "nil") isCreatingFamily=\(viewModel.isCreatingFamily) selectedGuides=\(onboardingState.selectedGuides.count) children=\(onboardingState.children.count)")
        guard let uid = appState.currentUserUID else {
            CrashLogger.debugLog("[Onboarding] Next blocked: currentUserUID is nil")
            return
        }
        viewModel.completeOnboarding(
            uid: uid,
            onboardingState: onboardingState,
            onSuccess: {
                appState.currentFlow = .tutorial
            },
            onCrash: { error, action in
                CrashLogger.recordError(
                    error, context: ["action": action]
                )
            }
        )
    }
}
