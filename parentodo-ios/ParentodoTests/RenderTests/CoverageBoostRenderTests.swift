import Testing
import SwiftUI
@testable import Parentodo

// MARK: - RootView Render Tests (covers all flow branches)

@Suite("RootView Render")
struct RootViewRenderTests {
    @MainActor
    private static func renderFlow(_ flow: AppState.AppFlow) -> CGImage? {
        let appState = RenderTestHelpers.makeAppState(flow: flow)
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let coordinator = RescheduleCoordinator(notificationCenter: MockNotificationCenter())
        let auth = MockAuthRepository()
        let session = MockSession(auth: auth)
        let userRepository = MockUserRepository()
        let familyRepository = MockFamilyRepository()
        let view = RootView(
            authRepository: auth,
            userRepository: userRepository,
            familyRepository: familyRepository,
            loginViewModel: LoginViewModel(signIn: SignInService(
                authRepository: auth, userRepository: MockUserRepository(),
                session: session
            )),
            familyOnboardingService: FamilyOnboardingService(
                familyRepository: familyRepository,
                userRepository: userRepository,
                store: store
            ),
            session: session
        ).environment(appState).environment(store).environment(coordinator)
            .environment(NotificationResponseInbox())
            .frame(width: 393, height: 852)
        return ImageRenderer(content: view.feltRasterization(.inline)).cgImage
    }

    @Test("renders splash flow")
    @MainActor func splashFlow() {
        #expect(Self.renderFlow(.splash) != nil)
    }

    @Test("renders start flow")
    @MainActor func startFlow() {
        #expect(Self.renderFlow(.start) != nil)
    }

    @Test("renders login flow")
    @MainActor func loginFlow() {
        #expect(Self.renderFlow(.login) != nil)
    }

    @Test("renders onboarding flow")
    @MainActor func onboardingFlow() {
        #expect(Self.renderFlow(.onboarding) != nil)
    }

    @Test("renders tutorial flow")
    @MainActor func tutorialFlow() {
        #expect(Self.renderFlow(.tutorial) != nil)
    }

    @Test("renders main flow")
    @MainActor func mainFlow() {
        #expect(Self.renderFlow(.main) != nil)
    }
}

// MARK: - TutorialView Render Tests

@Suite("TutorialView Full Render")
struct TutorialViewFullRenderTests {
    @Test("renders intro text page")
    @MainActor func introPage() {
        let image = RenderTestHelpers.renderWithAppState(TutorialView(), flow: .tutorial)
        #expect(image != nil)
    }
}

// MARK: - ParentodoApp Extract Tests

@Suite("ParentodoApp Logic")
struct ParentodoAppLogicTests {
    @Test("extractInviteToken returns token from path-based invite URL")
    func validInviteURL() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/abc123")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == "abc123")
    }

    @Test("extractInviteToken returns token from dev invite URL")
    func devInviteURL() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/dev/invite/xyz789")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == "xyz789")
    }

    @Test("extractInviteToken returns nil for non-invite path")
    func nonInvitePath() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/other/page")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == nil)
    }

    @Test("extractInviteToken returns nil for empty token")
    func emptyToken() {
        let url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/invite/")!
        let token = ParentodoApp.extractInviteToken(from: url)
        #expect(token == nil)
    }
}
