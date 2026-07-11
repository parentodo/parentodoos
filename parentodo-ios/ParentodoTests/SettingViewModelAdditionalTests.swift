import Testing
@testable import Parentodo

@Suite("SettingViewModel Additional")
struct SettingViewModelAdditionalTests {

    @MainActor
    private static func makeSUT(
        authError: Error? = nil
    ) -> (SettingViewModel, MockAuthRepository, AppState) {
        let auth = MockAuthRepository()
        auth.stubbedError = authError
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "test-uid"
        let vm = SettingViewModel(
            authRepository: auth,
            todoRepository: MockTodoRepository(),
            appState: appState
        )
        vm.configureInvite(
            userRepository: MockUserRepository(),
            familyRepository: MockFamilyRepository()
        )
        return (vm, auth, appState)
    }

    @Test("showLogoutConfirmation can be toggled")
    @MainActor func toggleConfirmation() {
        let (vm, _, _) = Self.makeSUT()
        #expect(vm.showLogoutConfirmation == false)
        vm.showLogoutConfirmation = true
        #expect(vm.showLogoutConfirmation == true)
        vm.showLogoutConfirmation = false
        #expect(vm.showLogoutConfirmation == false)
    }

    @Test("logoutError can be set and cleared")
    @MainActor func logoutErrorManipulation() {
        let (vm, _, _) = Self.makeSUT()
        #expect(vm.logoutError == nil)
        vm.logoutError = "Test error"
        #expect(vm.logoutError == "Test error")
        vm.logoutError = nil
        #expect(vm.logoutError == nil)
    }

    @Test("performLogout clears pendingMagicLinkURL on success")
    @MainActor func clearsPendingMagicLink() async {
        let (vm, _, appState) = Self.makeSUT()
        appState.pendingMagicLinkURL = URL(string: "https://example.com")
        await vm.requestLogoutConfirmation()
        await vm.performLogout()
        #expect(appState.pendingMagicLinkURL == nil)
    }

    @Test("performLogout clears currentUserUID on success")
    @MainActor func clearsCurrentUserUID() async {
        let (vm, _, appState) = Self.makeSUT()
        #expect(appState.currentUserUID == "test-uid")
        await vm.requestLogoutConfirmation()
        await vm.performLogout()
        #expect(appState.currentUserUID == nil)
    }

    @Test("performLogout sets flow to login on success")
    @MainActor func setsFlowToLogin() async {
        let (vm, _, appState) = Self.makeSUT()
        #expect(appState.currentFlow == .main)
        await vm.requestLogoutConfirmation()
        await vm.performLogout()
        #expect(appState.currentFlow == .login)
    }

    @Test("performLogout error preserves app state")
    @MainActor func errorPreservesState() async {
        let (vm, _, appState) = Self.makeSUT(authError: AuthError.noRootViewController)
        appState.currentUserUID = "uid-to-preserve"
        await vm.requestLogoutConfirmation()
        await vm.performLogout()
        // Authentication failure must leave AppState untouched while surfacing the error.
        #expect(vm.logoutError != nil)
        #expect(appState.currentUserUID == "uid-to-preserve")
        #expect(appState.currentFlow == .main)
    }

    @Test("multiple performLogout calls are guarded")
    @MainActor func concurrentGuard() async {
        let (vm, auth, _) = Self.makeSUT()
        vm.isLoggingOut = true
        await vm.performLogout()
        // signOut should not have been called since isLoggingOut was already true
        #expect(auth.signOutCalled == false)
    }
}
