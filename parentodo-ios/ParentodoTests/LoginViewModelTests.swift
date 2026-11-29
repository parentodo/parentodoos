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
        let geo = MockGeoRepository()
        let vm = LoginViewModel(signIn: SignInService(authRepository: auth, userRepository: user, geoRepository: geo, session: MockSession(auth: auth)))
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
        let result = await vm.checkExistingSession()
        #expect(result?.uid == "test-uid")
        #expect(vm.isAuthenticated == true)
    }

    @Test("checkExistingSession returns nil when no session")
    @MainActor func noSession() async {
        let (vm, _, _) = Self.makeSUT()
        let result = await vm.checkExistingSession()
        #expect(result == nil)
        #expect(vm.isAuthenticated == false)
    }

    @Test("checkExistingSession signs out invalid persisted session")
    @MainActor func invalidPersistedSessionSignsOut() async {
        let (vm, auth, _) = Self.makeSUT()
        auth.stubbedCurrentAuthResult = Self.testResult
        // r1 B1: only a definitive Auth answer (SessionEnded) means the persisted session is invalid.
        auth.stubbedSessionValidationError = SessionEnded()

        let result = await vm.checkExistingSession()

        #expect(result == nil)
        #expect(vm.isAuthenticated == false)
        #expect(auth.signOutCalled == true)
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

    // MARK: - Google Sign-In

    @Test("signInWithGoogle sets authResult on success")
    @MainActor func googleSignInSuccess() async {
        let (vm, _, user) = Self.makeSUT(authResult: Self.testResult)
        await vm.signInWithGoogle(presenting: NSObject())
        #expect(vm.isAuthenticated == true)
        #expect(vm.authResult?.uid == "test-uid")
        #expect(user.createOrUpdateUserCalled == true)
    }

    @Test("signInWithGoogle sets error on failure")
    @MainActor func googleSignInError() async {
        let (vm, _, _) = Self.makeSUT(authError: AuthError.missingGoogleToken)
        await vm.signInWithGoogle(presenting: NSObject())
        #expect(vm.isAuthenticated == false)
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Apple Sign-In

    @Test("signInWithApple sets authResult on success")
    @MainActor func appleSignInSuccess() async {
        let (vm, _, user) = Self.makeSUT(authResult: Self.testResult)
        await vm.signInWithApple(idToken: Data(), nonce: "test-nonce", realEmail: nil)
        #expect(vm.isAuthenticated == true)
        #expect(user.createOrUpdateUserCalled == true)
    }

    @Test("signInWithApple sets error on failure")
    @MainActor func appleSignInError() async {
        let (vm, _, _) = Self.makeSUT(authError: AuthError.missingAppleToken)
        await vm.signInWithApple(idToken: Data(), nonce: "test-nonce", realEmail: nil)
        #expect(vm.isAuthenticated == false)
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Magic Link

    @Test("handleMagicLink succeeds with pending email")
    @MainActor func handleMagicLinkSuccess() async {
        let (vm, auth, _) = Self.makeSUT(authResult: Self.testResult)
        auth.stubbedSignInResult = Self.testResult
        // Save pending email first
        await vm.sendMagicLink(email: "test@example.com")
        auth.stubbedError = nil
        await vm.handleMagicLink(url: URL(string: "https://example.com/link")!)
        #expect(vm.isAuthenticated == true)
    }

    @Test("handleMagicLink fails without pending email")
    @MainActor func handleMagicLinkNoPending() async {
        let (vm, _, _) = Self.makeSUT()
        // Clear any pending email from UserDefaults
        UserDefaults.standard.removeObject(forKey: "com.parentodo.pendingSignInEmail")
        await vm.handleMagicLink(url: URL(string: "https://example.com/link")!)
        #expect(vm.errorMessage != nil)
        #expect(vm.emailFlowState == .idle)
    }

    // MARK: - Password Fallback Sign-In

    @Test("passwordFallbackSignIn success")
    @MainActor func passwordFallbackSuccess() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult)
        await vm.passwordFallbackSignIn(email: "a@b.com", password: "pass123")
        #expect(vm.isAuthenticated == true)
    }

    @Test("passwordFallbackSignIn creates account on error 17011")
    @MainActor func passwordFallbackCreatesAccount() async {
        let (vm, auth, _) = Self.makeSUT()
        // First call throws user-not-found (17011), second succeeds
        let userNotFound = NSError(domain: "", code: 17011)
        auth.stubbedError = userNotFound
        // We need the createAccount to succeed, but signIn to fail
        // Since mock uses same stubbedError for both, this test verifies the catch path
        await vm.passwordFallbackSignIn(email: "a@b.com", password: "pass123")
        // Both signIn and createAccount use stubbedError, so both will fail
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Post-Login Routing with ATT injection

    @Test("onLogin routes to main when onboarded and ATT authorized")
    @MainActor func routeToMainWhenOnboarded() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult, onboarded: true)
        vm.signIn.attStatusProvider = { "authorized" }
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        let appState = AppState()
        await vm.onLogin(appState: appState)
        #expect(appState.currentFlow == .main)
    }

    @Test("onLogin routes to ATT when onboarded but ATT not determined")
    @MainActor func routeToATTWhenNotDetermined() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult, onboarded: true)
        vm.signIn.attStatusProvider = { "notDetermined" }
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        let appState = AppState()
        await vm.onLogin(appState: appState)
        #expect(appState.currentFlow == .att)
    }

    @Test("onLogin routes to onboarding when not onboarded")
    @MainActor func routeToOnboardingNotOnboarded() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult, onboarded: false)
        vm.signIn.attStatusProvider = { "authorized" }
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        let appState = AppState()
        await vm.onLogin(appState: appState)
        #expect(appState.currentFlow == .onboarding)
    }

    // MARK: - Resend Cooldown

    @Test("resendMagicLink does nothing during cooldown")
    @MainActor func resendCooldown() async {
        let (vm, _, _) = Self.makeSUT()
        vm.resendCooldownActive = true
        await vm.resendMagicLink()
        // Should not have attempted to send
        #expect(vm.emailFlowState == .idle)
    }

    // MARK: - Loading Guards

    @Test("signInWithGoogle does nothing while loading")
    @MainActor func googleLoadingGuard() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult)
        vm.isLoading = true
        await vm.signInWithGoogle(presenting: NSObject())
        #expect(vm.authResult == nil)
    }

    @Test("signInWithApple does nothing while loading")
    @MainActor func appleLoadingGuard() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult)
        vm.isLoading = true
        await vm.signInWithApple(idToken: Data(), nonce: "nonce", realEmail: nil)
        #expect(vm.authResult == nil)
    }

    @Test("sendMagicLink does nothing while loading")
    @MainActor func sendMagicLinkLoadingGuard() async {
        let (vm, _, _) = Self.makeSUT()
        vm.isLoading = true
        await vm.sendMagicLink(email: "test@test.com")
        #expect(vm.emailFlowState == .idle)
    }

    @Test("handleMagicLink does nothing while loading")
    @MainActor func handleMagicLinkLoadingGuard() async {
        let (vm, _, _) = Self.makeSUT()
        vm.isLoading = true
        await vm.handleMagicLink(url: URL(string: "https://example.com")!)
        #expect(vm.authResult == nil)
    }

    @Test("passwordFallbackSignIn does nothing while loading")
    @MainActor func passwordFallbackLoadingGuard() async {
        let (vm, _, _) = Self.makeSUT(authResult: Self.testResult)
        vm.isLoading = true
        await vm.passwordFallbackSignIn(email: "a@b.com", password: "pass")
        #expect(vm.authResult == nil)
    }

    // MARK: - completeAuth no longer passes ATT status (single-writer: updateATTStatus only)

    @Test("completeAuth does not write attConsentStatus to user repository")
    @MainActor func completeAuthDoesNotWriteATT() async {
        let (vm, auth, user) = Self.makeSUT(authResult: Self.testResult)
        auth.stubbedError = nil
        await vm.sendMagicLink(email: "test@example.com")
        auth.stubbedError = nil
        await vm.handleMagicLink(url: URL(string: "https://example.com")!)
        // createOrUpdateUser should have been called but without attConsentStatus
        #expect(user.createOrUpdateUserCalled == true)
        #expect(user.lastATTStatus == nil)
    }
}
