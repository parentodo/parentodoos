import Testing
@testable import Parentodo

@Suite("SettingViewModel")
struct SettingViewModelTests {
    private struct TestFailure: Error {}

    @MainActor
    private static func makeSUT(
        authError: Error? = nil
    ) -> (SettingViewModel, MockAuthRepository, MockTodoRepository, MockUserRepository, AppState) {
        let auth = MockAuthRepository()
        auth.stubbedError = authError
        let todo = MockTodoRepository()
        let user = MockUserRepository()
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(
            authRepository: auth,
            todoRepository: todo,
            appState: appState
        )
        viewModel.configureInvite(userRepository: user, familyRepository: MockFamilyRepository())
        return (viewModel, auth, todo, user, appState)
    }

    @Test("logout confirmation loads an empty pending summary before presenting")
    @MainActor func emptySummaryConfirmation() async {
        let (viewModel, _, _, _, _) = Self.makeSUT()

        await viewModel.requestLogoutConfirmation()

        #expect(viewModel.showLogoutConfirmation)
        #expect(viewModel.pendingSummary?.hasPendingMutations == false)
        #expect(
            viewModel.confirmationMessage.contains(
                AppStrings.localized(
                    "settings.pending.none",
                    defaultValue: "There are no pending changes."
                )
            )
        )
    }

    @Test("logout confirmation warns with the exact pending mutation count")
    @MainActor func pendingSummaryWarning() async {
        let (viewModel, _, todo, _, _) = Self.makeSUT()
        todo.pendingSummary = TodoMutationPendingSummary(count: 3, earliestSequence: 4)

        await viewModel.requestLogoutConfirmation()

        #expect(viewModel.showLogoutConfirmation)
        let warning = String(
            format: AppStrings.localized(
                "settings.pending.count",
                defaultValue: "%d pending changes remain."
            ),
            3
        )
        let expected = String(
            format: AppStrings.localized(
                "settings.logout.confirm_pending",
                defaultValue: "Logging out clears pending changes on this device. %@ Continue?"
            ),
            warning
        )
        #expect(viewModel.confirmationMessage == expected)
    }

    @Test("summary failure blocks destructive confirmation")
    @MainActor func summaryFailureBlocksConfirmation() async {
        let (viewModel, _, todo, _, _) = Self.makeSUT()
        todo.pendingSummaryError = TestFailure()

        await viewModel.requestLogoutConfirmation()

        #expect(viewModel.showLogoutConfirmation == false)
        #expect(viewModel.pendingSummaryError != nil)
    }

    @Test("logout clears the family queue before signing out")
    @MainActor func performLogoutSuccess() async {
        let (viewModel, auth, todo, _, appState) = Self.makeSUT()
        await viewModel.requestLogoutConfirmation()

        await viewModel.performLogout()

        #expect(todo.clearedPendingFamilyId == "mock-family-id")
        #expect(auth.signOutCalled)
        #expect(viewModel.eventEvidence == [
            "logout.queue.cleanup.started",
            "logout.queue.cleanup.committed",
            "logout.auth.signOut.started",
            "logout.auth.signOut.committed"
        ])
        #expect(appState.currentFlow == .login)
        #expect(appState.currentUserUID == nil)
    }

    @Test("queue cleanup failure prevents sign out and preserves app state")
    @MainActor func cleanupFailurePreventsLogout() async {
        let (viewModel, auth, todo, _, appState) = Self.makeSUT()
        todo.clearPendingError = TestFailure()
        await viewModel.requestLogoutConfirmation()

        await viewModel.performLogout()

        #expect(auth.signOutCalled == false)
        #expect(appState.currentFlow == .main)
        #expect(appState.currentUserUID == "test-uid")
        #expect(viewModel.logoutError != nil)
    }

    @Test("leaving a family departs remotely before cleaning the local queue")
    @MainActor func performLeaveSuccess() async {
        let auth = MockAuthRepository()
        let todo = MockTodoRepository()
        let family = MockFamilyRepository()
        let user = MockUserRepository()
        let state = AppState()
        state.currentFlow = .main
        state.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(authRepository: auth, todoRepository: todo, appState: state)
        viewModel.configureInvite(userRepository: user, familyRepository: family)

        await viewModel.requestLeaveConfirmation(memberID: "member-1")
        await viewModel.performLeave()

        #expect(family.departParentCalled)
        #expect(todo.clearedPendingFamilyId == "mock-family-id")
        #expect(viewModel.eventEvidence == [
            "leave.remoteDeparture.started",
            "leave.remoteDeparture.committed",
            "leave.queue.cleanup.started",
            "leave.queue.cleanup.committed"
        ])
        #expect(state.currentFlow == .onboarding)
    }

    @Test("post-departure queue cleanup failure still transitions to onboarding")
    @MainActor func performLeaveCleanupFailure() async {
        let auth = MockAuthRepository()
        let todo = MockTodoRepository()
        todo.clearPendingError = TestFailure()
        let family = MockFamilyRepository()
        let user = MockUserRepository()
        let state = AppState()
        state.currentFlow = .main
        state.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(authRepository: auth, todoRepository: todo, appState: state)
        viewModel.configureInvite(userRepository: user, familyRepository: family)

        await viewModel.requestLeaveConfirmation(memberID: "member-1")
        await viewModel.performLeave()

        #expect(family.departParentCalled)
        #expect(state.currentFlow == .onboarding)
        #expect(viewModel.logoutError != nil)
        #expect(viewModel.eventEvidence == [
            "leave.remoteDeparture.started",
            "leave.remoteDeparture.committed",
            "leave.queue.cleanup.started",
            "leave.queue.cleanup.failed"
        ])
    }
    @Test("concurrent logout guard performs no auth side effect")
    @MainActor func performLogoutGuard() async {
        let (viewModel, auth, _, _, _) = Self.makeSUT()
        viewModel.isLoggingOut = true

        await viewModel.performLogout()

        #expect(auth.signOutCalled == false)
        #expect(viewModel.isLoggingOut)
    }

    @Test("missing invite dependencies produce a diagnosed error")
    @MainActor func missingInviteDependenciesAreVisible() {
        let auth = MockAuthRepository()
        let state = AppState()
        state.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(authRepository: auth, appState: state)

        viewModel.createAndShareInvite()

        #expect(viewModel.inviteError != nil)
        #expect(viewModel.isCreatingInvite == false)
    }
}
