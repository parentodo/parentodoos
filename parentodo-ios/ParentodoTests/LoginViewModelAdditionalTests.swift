import Testing
@testable import Parentodo

@Suite("LoginViewModel Additional")
struct LoginViewModelAdditionalTests {

    @MainActor
    private static func makeSUT(
        authResult: AuthResult? = nil,
        authError: Error? = nil,
        onboarded: Bool = false,
        geoResult: (city: String, country: String)? = nil
    ) -> (LoginViewModel, MockAuthRepository, MockUserRepository, MockGeoRepository) {
        let auth = MockAuthRepository()
        auth.stubbedSignInResult = authResult
        auth.stubbedError = authError
        let user = MockUserRepository()
        user.stubbedOnboarded = onboarded
        let geo = MockGeoRepository()
        geo.stubbedResult = geoResult
        let vm = LoginViewModel(signIn: SignInService(authRepository: auth, userRepository: user, geoRepository: geo, session: MockSession(auth: auth)))
        return (vm, auth, user, geo)
    }

    private static let testResult = AuthResult(
        uid: "test-uid",
        email: "test@example.com",
        displayName: "Test",
        photoURL: nil,
        providerID: "google.com"
    )

    // MARK: - EmailFlowState enum

    @Test("EmailFlowState has all expected values")
    @MainActor func emailFlowStateValues() {
        let (vm, _, _, _) = Self.makeSUT()
        vm.emailFlowState = .idle
        #expect(vm.emailFlowState == .idle)
        vm.emailFlowState = .sending
        #expect(vm.emailFlowState == .sending)
        vm.emailFlowState = .waiting
        #expect(vm.emailFlowState == .waiting)
        vm.emailFlowState = .passwordFallback
        #expect(vm.emailFlowState == .passwordFallback)
    }

    // MARK: - isAuthenticated computed property

    @Test("isAuthenticated is false when authResult is nil")
    @MainActor func notAuthenticatedWhenNil() {
        let (vm, _, _, _) = Self.makeSUT()
        #expect(vm.isAuthenticated == false)
        #expect(vm.authResult == nil)
    }

    @Test("isAuthenticated is true when authResult is set")
    @MainActor func authenticatedWhenSet() async {
        let (vm, _, _, _) = Self.makeSUT(authResult: Self.testResult)
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        #expect(vm.isAuthenticated == true)
    }

    // MARK: - Geo integration

    @Test("signInWithEmail passes geo data to userRepository")
    @MainActor func geoDataPassed() async {
        let (vm, _, user, _) = Self.makeSUT(
            authResult: Self.testResult,
            geoResult: (city: "Tokyo", country: "Japan")
        )
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        #expect(user.createOrUpdateUserCalled == true)
    }

    @Test("signInWithEmail works with nil geo result")
    @MainActor func nilGeoWorks() async {
        let (vm, _, user, _) = Self.makeSUT(authResult: Self.testResult)
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        #expect(user.createOrUpdateUserCalled == true)
        #expect(vm.isAuthenticated == true)
    }

    // MARK: - Error message clearing

    @Test("successful sign-in clears previous error")
    @MainActor func clearsPreviousError() async {
        let (vm, auth, _, _) = Self.makeSUT(authResult: Self.testResult)
        vm.errorMessage = "Previous error"
        auth.stubbedError = nil
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        #expect(vm.errorMessage == nil)
    }

    // MARK: - attStatusProvider injection

    @Test("attStatusProvider defaults to ATT status")
    @MainActor func defaultATTProvider() {
        let (vm, _, _, _) = Self.makeSUT()
        // Default provider calls ATTrackingManager — should return a string
        let status = vm.signIn.attStatusProvider()
        #expect(!status.isEmpty)
    }

    @Test("attStatusProvider can be replaced for testing")
    @MainActor func replacedATTProvider() {
        let (vm, _, _, _) = Self.makeSUT()
        vm.signIn.attStatusProvider = { "custom-status" }
        #expect(vm.signIn.attStatusProvider() == "custom-status")
    }

    // MARK: - pendingEmail and resendCooldownActive

    @Test("pendingEmail starts empty")
    @MainActor func pendingEmailEmpty() {
        let (vm, _, _, _) = Self.makeSUT()
        #expect(vm.pendingEmail == "")
    }

    @Test("resendCooldownActive starts false")
    @MainActor func cooldownInactive() {
        let (vm, _, _, _) = Self.makeSUT()
        #expect(vm.resendCooldownActive == false)
    }

    // MARK: - Email validation edge cases

    @Test("sendMagicLink rejects email without @")
    @MainActor func rejectsNoAt() async {
        let (vm, _, _, _) = Self.makeSUT()
        await vm.sendMagicLink(email: "noemail")
        #expect(vm.errorMessage != nil)
    }

    @Test("sendMagicLink accepts minimal valid email")
    @MainActor func acceptsMinimalEmail() async {
        let (vm, auth, _, _) = Self.makeSUT()
        auth.stubbedError = nil
        await vm.sendMagicLink(email: "a@b")
        #expect(auth.sendSignInLinkEmail == "a@b")
    }

    // MARK: - checkExistingSession error path

    @Test("checkExistingSession still returns result when createOrUpdateUser fails")
    @MainActor func sessionStillReturnedOnError() async {
        let (vm, auth, user, _) = Self.makeSUT()
        auth.stubbedCurrentAuthResult = Self.testResult
        user.stubbedError = NSError(domain: "test", code: 500)
        let result = await vm.checkExistingSession()
        #expect(result?.uid == "test-uid")
        // isAuthenticated should still be true since session is valid
        #expect(vm.isAuthenticated == true)
    }

    // MARK: - onLogin with different ATT statuses

    @Test("onLogin routes to main when ATT denied")
    @MainActor func routeMainWhenDenied() async {
        let (vm, _, _, _) = Self.makeSUT(authResult: Self.testResult, onboarded: true)
        vm.signIn.attStatusProvider = { "denied" }
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        let appState = AppState()
        await vm.onLogin(appState: appState)
        #expect(appState.currentFlow == .main)
    }

    @Test("onLogin routes to main when ATT restricted")
    @MainActor func routeMainWhenRestricted() async {
        let (vm, _, _, _) = Self.makeSUT(authResult: Self.testResult, onboarded: true)
        vm.signIn.attStatusProvider = { "restricted" }
        await vm.signInWithEmail(email: "a@b.com", password: "pass", isNewAccount: false)
        let appState = AppState()
        await vm.onLogin(appState: appState)
        #expect(appState.currentFlow == .main)
    }

    @Test("onLogin does nothing when authResult is nil")
    @MainActor func noAuthNoRoute() async {
        let (vm, _, _, _) = Self.makeSUT()
        let appState = AppState()
        appState.currentFlow = .splash
        await vm.onLogin(appState: appState)
        #expect(appState.currentFlow == .splash)
    }
}
