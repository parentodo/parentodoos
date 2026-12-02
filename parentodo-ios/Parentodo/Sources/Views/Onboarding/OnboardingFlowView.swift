import SwiftUI

struct OnboardingFlowView: View {
    @Environment(AppState.self) private var appState
    @State private var onboardingState: OnboardingState
    @State private var viewModel: OnboardingFlowViewModel
    @State private var showsCompletion = false

    private let inviteToken: String?
    private let inviteFamilyId: String?
    private let familyDataStore: FamilyDataStore

    init(
        userRepository: UserRepositoryProtocol,
        familyRepository: FamilyRepositoryProtocol,
        familyDataStore: FamilyDataStore,
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) {
        self.inviteToken = inviteToken
        self.inviteFamilyId = inviteFamilyId
        self.familyDataStore = familyDataStore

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
                        guideCount: onboardingState.selectedGuideCount,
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
        .background(DSColor.surfacePage)
        .dsModal(presentedJoinErrorModal)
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
                guides: familyDataStore.guides,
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
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            finishCompletion()
        }
    }

    private func finishCompletion() {
        appState.currentFlow = .tutorial
    }
}

extension OnboardingFlowView {
    private var presentedJoinErrorModal: DSModal<EmptyView>? {
        guard let message = viewModel.joinError else { return nil }
        return Self.joinErrorModal(
            message: message,
            retryable: viewModel.joinErrorIsRetryable,
            dismiss: { viewModel.joinError = nil },
            retry: {
                viewModel.joinError = nil
                triggerCompleteOnboarding()
            }
        )
    }

    static func joinErrorModal(
        message: String,
        retryable: Bool,
        dismiss: @escaping @MainActor () -> Void,
        retry: @escaping @MainActor () -> Void
    ) -> DSModal<EmptyView> {
        let ok = DSAction(
            AppStrings.common("app.action.ok", defaultValue: "OK"),
            accessibilityIdentifier: "onboarding-join-error-ok",
            perform: dismiss
        )
        let actions: [DSRoleAction] = retryable
            ? [
                DSRoleAction(.secondary, ok),
                DSRoleAction(
                    .primary,
                    DSAction(
                        AppStrings.onboarding("onboarding.error.retry", defaultValue: "Try again"),
                        accessibilityIdentifier: "onboarding-join-error-retry",
                        perform: retry
                    )
                )
            ]
            : [DSRoleAction(.primary, ok)]
        return DSModal(
            title: AppStrings.common("app.alert.error", defaultValue: "Error"),
            message: message,
            actions: actions
        )
    }
}
