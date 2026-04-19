import Testing
@testable import Parentodo

@Suite("SettingViewModel")
struct SettingViewModelTests {

    @MainActor
    private static func makeSUT(
        authError: Error? = nil
    ) -> (SettingViewModel, MockAuthRepository, AppState) {
        let auth = MockAuthRepository()
        auth.stubbedError = authError
        let appState = AppState()
        appState.currentFlow = .main
        appState.currentUserUID = "test-uid"
        let vm = SettingViewModel(authRepository: auth, appState: appState)
        return (vm, auth, appState)
    }

    @Test("initial state has no errors and is not logging out")
    @MainActor func initialState() {
        let (vm, _, _) = Self.makeSUT()
        #expect(vm.showLogoutConfirmation == false)
        #expect(vm.logoutError == nil)
        #expect(vm.isLoggingOut == false)
    }

    @Test("performLogout success sets flow to login and clears state")
    @MainActor func performLogoutSuccess() async {
        let (vm, auth, appState) = Self.makeSUT()
        await vm.performLogout()
        #expect(auth.signOutCalled == true)
        #expect(appState.currentFlow == .login)
        #expect(appState.currentUserUID == nil)
        #expect(appState.pendingMagicLinkURL == nil)
        #expect(vm.isLoggingOut == false)
    }

    @Test("performLogout error sets logoutError")
    @MainActor func performLogoutError() async {
        let (vm, _, _) = Self.makeSUT(authError: AuthError.missingGoogleToken)
        await vm.performLogout()
        #expect(vm.logoutError != nil)
        #expect(vm.isLoggingOut == false)
    }

    @Test("performLogout guards against concurrent calls")
    @MainActor func performLogoutGuard() async {
        let (vm, _, _) = Self.makeSUT()
        vm.isLoggingOut = true
        await vm.performLogout()
        // signOut should not have been called since isLoggingOut was true
        // isLoggingOut remains true since guard returned early
        #expect(vm.isLoggingOut == true)
    }

    @Test("performLogout resets isLoggingOut after completion")
    @MainActor func performLogoutResetsLoading() async {
        let (vm, _, _) = Self.makeSUT()
        #expect(vm.isLoggingOut == false)
        await vm.performLogout()
        #expect(vm.isLoggingOut == false)
    }
}
