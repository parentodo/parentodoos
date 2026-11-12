import SwiftUI

struct OnboardingFlowView: View {
    @Environment(AppState.self) private var appState
    @State private var onboardingState: OnboardingState
    @State private var viewModel: OnboardingFlowViewModel
    @State private var showsCompletion = false

    private let inviteToken: String?
    private let inviteFamilyId: String?

    init(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        familyDataStore: FamilyDataStore,
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) {
        self.inviteToken = inviteToken
        self.inviteFamilyId = inviteFamilyId

        let vm = OnboardingFlowViewModel(
            userRepository: userRepository,
            familyRepository: familyRepository,
            familyDataStore: familyDataStore,
            inviteToken: inviteToken,
            inviteFamilyId: inviteFamilyId
        )
        _viewModel = State(initialValue: vm)

        let initialStep: OnboardingState.OnboardingStep = inviteToken != nil
            ? .childCount
            : .invitePrompt
        let state = OnboardingState()
        state.step = initialStep
        _onboardingState = State(initialValue: state)
    }

    var body: some View {
        NavigationStack {
            Group {
                if showsCompletion {
                    OnboardingCompletionView(
                        childCount: onboardingState.children.count,
                        guideCount: onboardingState.selectedGuides.count,
                        joinedFamily: viewModel.effectiveInviteToken != nil,
                        onContinue: finishCompletion
                    )
                    .analyticsScreen(.onboardingCompletion)
                } else if viewModel.isCreatingFamily {
                    OnboardingSavingView(
                        isJoining: viewModel.effectiveInviteToken != nil,
                        onBack: {}
                    )
                    .analyticsScreen(.onboardingSaving)
                } else {
                    content
                }
            }
        }
        .navigationBarBackButtonHidden()
        .background(Color.onboardingSurface)
        .alert(
            AppStrings.common("app.alert.error", defaultValue: "Error"),
            isPresented: Binding(
                get: { viewModel.joinError != nil },
                set: { if !$0 { viewModel.joinError = nil } }
            )
        ) {
            if viewModel.joinErrorIsRetryable {
                Button(
                    AppStrings.onboarding("onboarding.error.retry", defaultValue: "Try again")
                ) {
                    triggerCompleteOnboarding()
                }
            }
            Button(
                AppStrings.common("app.action.ok", defaultValue: "OK"),
                role: .cancel
            ) {
                viewModel.joinError = nil
            }
        } message: {
            Text(
                viewModel.joinError
                    ?? AppStrings.onboarding(
                        "onboarding.error.generic",
                        defaultValue: "We couldn't finish setup. Check your connection and try again."
                    )
            )
        }
        .onAppear(perform: synchronizeInvitePath)
        .onChange(of: inviteToken) { _, _ in
            synchronizeInvitePath()
        }
        .analyticsScreen(onboardingState.step) { AnalyticsScreen(onboardingStep: $0) }
    }

    @ViewBuilder
    private var content: some View {
        switch onboardingState.step {
        case .invitePrompt:
            InvitePromptView(
                onYes: {
                    viewModel.codeResolvedInvite = nil
                    onboardingState.step = .inviteCodeEntry
                },
                onNo: {
                    viewModel.codeResolvedInvite = nil
                    onboardingState.step = .childCount
                },
                onBack: { appState.currentFlow = .start }
            )
        case .inviteCodeEntry:
            InviteCodeEntryView(
                familyRepository: viewModel.familyRepo,
                onResolved: { invite in
                    viewModel.codeResolvedInvite = invite
                    onboardingState.step = .childCount
                },
                onBack: {
                    viewModel.codeResolvedInvite = nil
                    onboardingState.step = .invitePrompt
                }
            )
        case .childCount:
            ChildCountView(
                state: onboardingState,
                parentName: $viewModel.parentName,
                onBack: moveBackFromChildCount,
                isInvited: viewModel.effectiveInviteToken != nil
            )
        case .childProfile:
            ChildProfileView(
                state: onboardingState,
                onBack: { onboardingState.step = .childCount }
            )
        case .guideSelection:
            GuideSelectionView(
                state: onboardingState,
                isCompleting: viewModel.isCreatingFamily,
                onBack: moveBackFromGuides,
                onComplete: triggerCompleteOnboarding
            )
        }
    }

    private func synchronizeInvitePath() {
        viewModel.updateInvite(token: inviteToken, familyId: inviteFamilyId)
        guard inviteToken != nil else { return }
        if onboardingState.step == .invitePrompt || onboardingState.step == .inviteCodeEntry {
            onboardingState.step = .childCount
        }
    }

    private func moveBackFromChildCount() {
        if viewModel.inviteToken != nil {
            // Universal Link users entered onboarding from outside the flow.
            appState.currentFlow = .start
        } else if viewModel.codeResolvedInvite != nil {
            // Code-based invite users should be able to review or replace the code.
            onboardingState.step = .inviteCodeEntry
        } else {
            onboardingState.step = .invitePrompt
        }
    }

    private func moveBackFromGuides() {
        onboardingState.currentChildIndex = max(
            onboardingState.totalChildrenToRegister - 1,
            0
        )
        onboardingState.step = .childProfile
    }

    private func triggerCompleteOnboarding() {
        guard !viewModel.isCreatingFamily else { return }
        guard let uid = appState.currentUserUID else {
            viewModel.joinError = AppStrings.onboarding(
                "onboarding.error.session_expired",
                defaultValue: "Your sign-in session expired. Please sign in again."
            )
            appState.currentFlow = .login
            return
        }
        viewModel.completeOnboarding(
            uid: uid,
            onboardingState: onboardingState,
            onSuccess: showCompletion,
            onCrash: { error, action in
                CrashLogger.record(DiagnosticEvent(
                    error: error,
                    context: ["action": action]
                ))
            }
        )
    }

    private func showCompletion() {
        showsCompletion = true
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            finishCompletion()
        }
    }

    private func finishCompletion() {
        appState.currentFlow = .tutorial
    }
}
