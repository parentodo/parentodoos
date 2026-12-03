import Testing
import SwiftUI
@testable import Parentodo

// MARK: - TutorialView Subview Render Tests

@Suite("TutorialView Pages Render")
struct TutorialViewPagesRenderTests {
    @Test("renders tutorial view successfully")
    @MainActor func basicRender() {
        let image = RenderTestHelpers.renderWithAppState(TutorialView(), flow: .tutorial)
        #expect(image != nil)
    }

    @Test("renders at multiple sizes")
    @MainActor func multipleSizes() {
        let appState = RenderTestHelpers.makeAppState(flow: .tutorial)
        let view = TutorialView().environment(appState)

        // iPhone SE size
        let small = ImageRenderer(content: view.frame(width: 320, height: 568).feltRasterization(.inline)).cgImage
        #expect(small != nil)

        // iPhone 17 Pro Max size
        let large = ImageRenderer(content: view.frame(width: 430, height: 932).feltRasterization(.inline)).cgImage
        #expect(large != nil)
    }
}

// MARK: - OnboardingFlowView Additional Render

@Suite("OnboardingFlowView Steps Render Extra")
struct OnboardingFlowStepsRenderExtraTests {
    @Test("renders with invite token in appState")
    @MainActor func withInviteToken() {
        let appState = RenderTestHelpers.makeAppState(flow: .onboarding)
        appState.pendingInviteToken = "test-token"
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let view = OnboardingFlowView(
            onboardingService: FamilyOnboardingService(
                familyRepository: MockFamilyRepository(),
                userRepository: MockUserRepository(),
                store: store
            ),
            familyDataStore: store
        ).environment(appState)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}
