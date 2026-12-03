import Foundation
import Testing
import SwiftUI
@testable import Parentodo

@Suite("SplashView Render")
struct SplashViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let image = RenderTestHelpers.renderWithAppState(SplashView(), flow: .splash)
        #expect(image != nil)
    }

}

@Suite("StartView Render")
struct StartViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let image = RenderTestHelpers.renderWithAppState(StartView(), flow: .start)
        #expect(image != nil)
    }

}

@Suite("LoginView Render")
struct LoginViewRenderTests {
    @MainActor
    private static func makeSUT(
        flowState: LoginViewModel.EmailFlowState = .idle
    ) -> LoginView {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let vm = LoginViewModel(signIn: SignInService(authRepository: auth, userRepository: user, session: MockSession(auth: auth)))
        vm.emailFlowState = flowState
        return LoginView(viewModel: vm)
    }

    @Test("renders idle state")
    @MainActor func idleRender() {
        let view = Self.makeSUT(flowState: .idle)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

    @Test("renders waiting state")
    @MainActor func waitingRender() {
        let view = Self.makeSUT(flowState: .waiting)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

    @Test("renders passwordFallback state")
    @MainActor func passwordFallbackRender() {
        let view = Self.makeSUT(flowState: .passwordFallback)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

    @Test("renders loading state")
    @MainActor func loadingRender() {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let vm = LoginViewModel(signIn: SignInService(authRepository: auth, userRepository: user, session: MockSession(auth: auth)))
        vm.isLoading = true
        let view = LoginView(viewModel: vm)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

    @Test("renders error state")
    @MainActor func errorRender() {
        let auth = MockAuthRepository()
        let user = MockUserRepository()
        let vm = LoginViewModel(signIn: SignInService(authRepository: auth, userRepository: user, session: MockSession(auth: auth)))
        vm.errorMessage = "テストエラー"
        let view = LoginView(viewModel: vm)
        let image = RenderTestHelpers.renderWithAppState(view, flow: .login)
        #expect(image != nil)
    }

}

@Suite("OnboardingFlowView Render")
struct OnboardingFlowViewRenderTests {
    @Test("renders childCount step")
    @MainActor func childCountRender() {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let view = OnboardingFlowView(
            onboardingService: FamilyOnboardingService(
                familyRepository: family,
                userRepository: user,
                store: store
            ),
            familyDataStore: store
        )
        let image = RenderTestHelpers.renderWithAppState(view, flow: .onboarding)
        #expect(image != nil)
    }

}

@Suite("OnboardingFlowView Steps Render")
struct OnboardingFlowViewStepsRenderTests {
    @Test("renders childProfile step")
    @MainActor func childProfileRender() {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let view = OnboardingFlowView(
            onboardingService: FamilyOnboardingService(
                familyRepository: family,
                userRepository: user,
                store: store
            ),
            familyDataStore: store
        )
        let image = RenderTestHelpers.renderWithAppState(view, flow: .onboarding)
        #expect(image != nil)
    }

    @Test("renders with invite token")
    @MainActor func inviteFlowRender() {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let view = OnboardingFlowView(
            onboardingService: FamilyOnboardingService(
                familyRepository: family,
                userRepository: user,
                store: store
            ),
            familyDataStore: store,
            inviteToken: "test-token",
            inviteFamilyId: "test-family"
        )
        let image = RenderTestHelpers.renderWithAppState(view, flow: .onboarding)
        #expect(image != nil)
    }

}

@Suite("ChildCountView Render")
struct ChildCountViewRenderTests {
    @Test("renders with count=1")
    @MainActor func singleChildRender() {
        let state = OnboardingState()
        state.selectedChildCount = 1
        let view = ChildCountView(state: state, parentName: .constant(""), onBack: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders with twins selected")
    @MainActor func twinsRender() {
        let state = OnboardingState()
        state.selectedChildCount = 2
        state.isTwins = true
        let view = ChildCountView(state: state, parentName: .constant(""), onBack: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

}

@Suite("ChildCountCard Render")
struct ChildCountCardRenderTests {
    @Test("renders selected")
    @MainActor func selectedCard() {
        let view = ChildCountCard(
            illustration: .singleBaby,
            imageAssetName: "child_single",
            label: "1人",
            isSelected: true
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders unselected")
    @MainActor func unselectedCard() {
        let view = ChildCountCard(
            illustration: .twins,
            imageAssetName: "child_twins",
            label: "双子",
            isSelected: false
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

}

@Suite("ChildProfileView Render")
struct ChildProfileViewRenderTests {
    @Test("renders first child")
    @MainActor func firstChildRender() {
        let state = OnboardingState()
        state.selectedChildCount = 1
        state.currentChildIndex = 0
        let view = ChildProfileView(state: state, onBack: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders second child of two")
    @MainActor func secondChildRender() {
        let state = OnboardingState()
        state.selectedChildCount = 2
        state.currentChildIndex = 1
        let view = ChildProfileView(state: state, onBack: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

}

@Suite("TutorialView Render")
struct TutorialViewRenderTests {
    @Test("renders default page 0")
    @MainActor func defaultRender() {
        let view = TutorialView()
        let image = RenderTestHelpers.renderWithAppState(view, flow: .tutorial)
        #expect(image != nil)
    }

}

@Suite("AuthError")
struct AuthErrorTests {
    @Test("all error descriptions are non-nil")
    func errorDescriptions() {
        let cases: [AuthError] = [
            .noRootViewController,
            .missingGoogleToken,
            .missingAppleToken
        ]
        for error in cases {
            #expect(error.errorDescription != nil)
        }
    }

}
