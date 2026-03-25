import Testing
@testable import Parentodo

@Suite("LoginViewModel")
struct LoginViewModelTests {

    // MARK: - Helpers

    @MainActor
    private static func makeSUT(
        authResult: AuthResult? = nil,
        authError: Error? = nil,
        onboarded: Bool = false
    ) -> (LoginViewModel, MockAuthRepository, MockUserRepository) {
        let auth = MockAuthRepository()
        auth.stubbedSignInResult = authResult
        auth.stubbedError = authError
        let user = MockUserRepository()
        user.stubbedOnboarded = onboarded
        let vm = LoginViewModel(authRepository: auth, userRepository: user)
        return (vm, auth, user)
    }

    private static let testResult = AuthResult(
        uid: "test-uid",
        email: "test@example.com",
        displayName: "Test",
        photoURL: nil,
        providerID: "google.com"
    )

    // MARK: - Initial State

    @Test("initial state is not loading, no error, not authenticated")
    @MainActor func initialState() {
        let (vm, _, _) = Self.makeSUT()
        #expect(vm.isLoading == false)
        #expect(vm.errorMessage == nil)
        #expect(vm.isAuthenticated == false)
    }

    // MARK: - Email Validation

    @Test("sendMagicLink rejects invalid email")
    @MainActor func magicLinkInvalidEmail() async {
        let (vm, _, _) = Self.makeSUT()
        await vm.sendMagicLink(email: "not-an-email")
        #expect(vm.errorMessage != nil)
        #expect(vm.emailFlowState == .idle)
    }

    @Test("sendMagicLink accepts valid email")
    @MainActor func magicLinkValidEmail() async {
        let (vm, auth, _) = Self.makeSUT()
        auth.stubbedError = nil
        await vm.sendMagicLink(email: "user@example.com")
        #expect(auth.sendSignInLinkEmail == "user@example.com")
        #expect(vm.emailFlowState == .waiting)
        #expect(vm.pendingEmail == "user@example.com")
    }

    // MARK: - Loading Guard

    @Test("signInWithEmail does nothing while loading")
    @MainActor func loadingGuard() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult)
        vm.isLoading = true
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        // Should not have changed auth state since isLoading was true
        #expect(vm.authResult == nil)
    }

    // MARK: - Sign In Success

    @Test("signInWithEmail sets authResult on success")
    @MainActor func emailSignInSuccess() async {
        let (vm, _, user) = Self.makeSUT(authResult: Self.testResult)
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        #expect(vm.isAuthenticated == true)
        #expect(vm.authResult?.uid == "test-uid")
        #expect(user.createOrUpdateUserCalled == true)
        #expect(vm.isLoading == false)
    }

    @Test("signInWithEmail creates account when isNewAccount")
    @MainActor func emailCreateAccount() async {
        let (vm, _, user) = Self.makeSUT(authResult: Self.testResult)
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: true)
        #expect(vm.isAuthenticated == true)
        #expect(user.createOrUpdateUserCalled == true)
    }

    // MARK: - Sign In Error

    @Test("signInWithEmail sets errorMessage on failure")
    @MainActor func emailSignInError() async {
        let (vm, _, _) = Self.makeSUT(authError: AuthError.missingGoogleToken)
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        #expect(vm.isAuthenticated == false)
        #expect(vm.errorMessage != nil)
        #expect(vm.isLoading == false)
    }

    // MARK: - Session Check

    @Test("checkExistingSession returns result when session exists")
    @MainActor func existingSession() async {
        let (vm, auth, _) = Self.makeSUT()
        auth.stubbedCurrentAuthResult = Self.testResult
        let result = await vm.checkExistingSession(currentATTStatus: "authorized")
        #expect(result?.uid == "test-uid")
        #expect(vm.isAuthenticated == true)
    }

    @Test("checkExistingSession returns nil when no session")
    @MainActor func noSession() async {
        let (vm, _, _) = Self.makeSUT()
        let result = await vm.checkExistingSession(currentATTStatus: "authorized")
        #expect(result == nil)
        #expect(vm.isAuthenticated == false)
    }

    // MARK: - Post-Login Routing

    @Test("onLogin routes to onboarding when not onboarded")
    @MainActor func routeToOnboarding() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult, onboarded: false)
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        let appState = AppState()
        await vm.onLogin(appState: appState)
        #expect(appState.currentFlow == .onboarding)
    }

    // MARK: - Email Flow State

    @Test("showPasswordFallback transitions state")
    @MainActor func passwordFallbackState() {
        let (vm, _, _) = Self.makeSUT()
        vm.showPasswordFallback()
        #expect(vm.emailFlowState == .passwordFallback)
        vm.hidePasswordFallback()
        #expect(vm.emailFlowState == .waiting)
    }

    @Test("resetToIdle clears email flow")
    @MainActor func resetToIdle() {
        let (vm, _, _) = Self.makeSUT()
        vm.pendingEmail = "test@example.com"
        vm.emailFlowState = .waiting
        vm.resetToIdle()
        #expect(vm.emailFlowState == .idle)
        #expect(vm.pendingEmail == "")
        #expect(vm.errorMessage == nil)
    }
}
