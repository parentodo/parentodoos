import Testing
import SwiftUI
@testable import Parentodo

// MARK: - RootView Render Tests (covers all flow branches)

@Suite("RootView Render")
struct RootViewRenderTests {
    @MainActor
    private static func makeSUT(flow: AppState.AppFlow) -> some View {
        let appState = RenderTestHelpers.makeAppState(flow: flow)
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        return RootView(
            authRepository: MockAuthRepository(),
            userRepository: MockUserRepository(),
            familyRepository: MockFamilyRepository(),
            geoRepository: MockGeoRepository()
        ).environment(appState).environment(store)
    }

    @Test("renders splash flow")
    @MainActor func splashFlow() {
        let image = RenderTestHelpers.render(Self.makeSUT(flow: .splash))
        #expect(image != nil)
    }

    @Test("renders start flow")
    @MainActor func startFlow() {
        let image = RenderTestHelpers.render(Self.makeSUT(flow: .start))
        #expect(image != nil)
    }

    @Test("renders login flow")
    @MainActor func loginFlow() {
        let image = RenderTestHelpers.render(Self.makeSUT(flow: .login))
        #expect(image != nil)
    }

    @Test("renders onboarding flow")
    @MainActor func onboardingFlow() {
        let image = RenderTestHelpers.render(Self.makeSUT(flow: .onboarding))
        #expect(image != nil)
    }

    @Test("renders att flow")
    @MainActor func attFlow() {
        let image = RenderTestHelpers.render(Self.makeSUT(flow: .att))
        #expect(image != nil)
    }

    @Test("renders tutorial flow")
    @MainActor func tutorialFlow() {
        let image = RenderTestHelpers.render(Self.makeSUT(flow: .tutorial))
        #expect(image != nil)
    }

    @Test("renders main flow")
    @MainActor func mainFlow() {
        let image = RenderTestHelpers.render(Self.makeSUT(flow: .main))
        #expect(image != nil)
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
