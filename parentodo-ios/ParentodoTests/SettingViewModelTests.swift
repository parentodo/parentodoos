import Testing
@testable import Parentodo

@Suite("SettingViewModel")
struct SettingViewModelTests {
    private struct TestFailure: Error {}

    @MainActor
    private static func makeSUT(
        authError: Error? = nil
    ) -> (SettingViewModel, MockAuthRepository, MockUserRepository, AppState) {
        let auth = MockAuthRepository()
        auth.stubbedError = authError
        let user = MockUserRepository()
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(
            session: MockSession(auth: auth),
            appState: appState
        )
        viewModel.configureInvite(userRepository: user, familyRepository: MockFamilyRepository())
        return (viewModel, auth, user, appState)
    }

    @Test("REQ-013 logout confirmation does not inspect a removed local queue")
    @MainActor func req013LogoutConfirmationIsImmediate() async {
        let (viewModel, _, _, _) = Self.makeSUT()

        await viewModel.requestLogoutConfirmation()

        #expect(viewModel.showLogoutConfirmation)
        #expect(viewModel.confirmationAction == .logout)
        #expect(viewModel.logoutError == nil)
    }

    @Test("REQ-013 logout signs out without local queue cleanup")
    @MainActor func req013PerformLogoutSuccess() async {
        let (viewModel, auth, _, appState) = Self.makeSUT()
        await viewModel.requestLogoutConfirmation()

        await viewModel.performLogout()

        #expect(auth.signOutCalled)
        #expect(viewModel.eventEvidence == [
            "logout.auth.signOut.started",
            "logout.auth.signOut.committed"
        ])
        #expect(appState.currentFlow == .login)
        #expect(appState.currentUserUID == nil)
    }

    @Test("auth failure preserves app state")
    @MainActor func authFailurePreventsLogout() async {
        let (viewModel, auth, _, appState) = Self.makeSUT(authError: TestFailure())
        await viewModel.requestLogoutConfirmation()

        await viewModel.performLogout()

        #expect(auth.signOutCalled)
        #expect(appState.currentFlow == .main)
        #expect(appState.currentUserUID == "test-uid")
        #expect(viewModel.logoutError != nil)
    }

    @Test("leaving a family departs remotely without local queue cleanup")
    @MainActor func performLeaveSuccess() async {
        let auth = MockAuthRepository()
        let family = MockFamilyRepository()
        let user = MockUserRepository()
        let state = AppState()
        state.currentFlow = .main
        state.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(session: MockSession(auth: auth), appState: state)
        viewModel.configureInvite(userRepository: user, familyRepository: family)

        await viewModel.requestLeaveConfirmation(memberID: "member-1")
        await viewModel.performLeave()

        #expect(family.departParentCalled)
        #expect(viewModel.eventEvidence == [
            "leave.remoteDeparture.started",
            "leave.remoteDeparture.committed"
        ])
        #expect(state.currentFlow == .onboarding)
    }

    @Test("failed remote departure preserves main flow")
    @MainActor func performLeaveFailure() async {
        let auth = MockAuthRepository()
        let family = MockFamilyRepository()
        family.departParentError = TestFailure()
        let user = MockUserRepository()
        let state = AppState()
        state.currentFlow = .main
        state.currentUserUID = "test-uid"
        let viewModel = SettingViewModel(session: MockSession(auth: auth), appState: state)
        viewModel.configureInvite(userRepository: user, familyRepository: family)

        await viewModel.requestLeaveConfirmation(memberID: "member-1")
        await viewModel.performLeave()

        #expect(state.currentFlow == .main)
        #expect(viewModel.logoutError != nil)
        #expect(viewModel.eventEvidence == [
            "leave.remoteDeparture.started",
            "leave.remoteDeparture.failed"
        ])
    }
    @Test("concurrent logout guard performs no auth side effect")
    @MainActor func performLogoutGuard() async {
        let (viewModel, auth, _, _) = Self.makeSUT()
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
        let viewModel = SettingViewModel(session: MockSession(auth: auth), appState: state)

        viewModel.createAndShareInvite()

        #expect(viewModel.inviteError != nil)
        #expect(viewModel.isCreatingInvite == false)
    }
}
