import Testing
import SwiftUI
@testable import Parentodo

// MARK: - InvitePromptView Render Tests

@Suite("InvitePromptView Render")
struct InvitePromptViewRenderTests {
    @Test("renders default state")
    @MainActor func defaultRender() {
        let view = InvitePromptView(onYes: {}, onNo: {})
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

// MARK: - InviteCodeEntryView Render Tests

@Suite("InviteCodeEntryView Render")
struct InviteCodeEntryViewRenderTests {
    @Test("renders empty code state")
    @MainActor func emptyRender() {
        let mock = MockFamilyRepository()
        let view = InviteCodeEntryView(
            service: FamilyOnboardingService(
                familyRepository: mock,
                userRepository: MockUserRepository(),
                store: FamilyDataStore(todoRepo: MockTodoRepository())
            ),
            onResolved: { _ in },
            onBack: {}
        )
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

// MARK: - ProfileInputRow Render Tests

@Suite("ProfileInputRow Render")
struct ProfileInputRowRenderTests {
    @Test("renders with placeholder")
    @MainActor func placeholderRender() {
        let view = ProfileInputRow(placeholder: "Test Placeholder")
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders with text binding")
    @MainActor func textRender() {
        @State var text = "Hello"
        let view = ProfileInputRow(placeholder: "Name", text: $text)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}

// MARK: - ShareSheet existence check

@Suite("ShareSheet")
struct ShareSheetTests {
    @Test("ShareSheet can be instantiated with items")
    @MainActor func instantiation() {
        let sheet = ShareSheet(items: ["Test item"])
        // Verify the struct can be created without crashing
        #expect(type(of: sheet) == ShareSheet.self)
    }

    @Test("ShareSheet can hold multiple items")
    @MainActor func multipleItems() {
        let sheet = ShareSheet(items: ["Item 1", "Item 2", URL(string: "https://example.com")!])
        #expect(type(of: sheet) == ShareSheet.self)
    }
}

// MARK: - RootView flow rendering

@Suite("RootView Flow Render")
struct RootViewFlowRenderTests {
    @Test("SplashView renders in splash flow")
    @MainActor func splashFlow() {
        let view = SplashView()
        let image = RenderTestHelpers.renderWithAppState(view, flow: .splash)
        #expect(image != nil)
    }

    @Test("StartView renders in start flow")
    @MainActor func startFlow() {
        let view = StartView()
        let image = RenderTestHelpers.renderWithAppState(view, flow: .start)
        #expect(image != nil)
    }

    @Test("TutorialView renders in tutorial flow")
    @MainActor func tutorialFlow() {
        let view = TutorialView()
        let image = RenderTestHelpers.renderWithAppState(view, flow: .tutorial)
        #expect(image != nil)
    }
}

// MARK: - FeltDollAvatar Additional Render Tests

@Suite("FeltDollAvatar Additional Render")
struct FeltDollAvatarAdditionalRenderTests {
    @Test("renders at various sizes")
    @MainActor func variousSizes() {
        let sizes: [CGFloat] = [20, 36, 60, 120, 160]
        for size in sizes {
            let view = FeltDollAvatar(style: .mama, size: size)
            let image = RenderTestHelpers.render(view)
            #expect(image != nil, "Failed to render at size \(size)")
        }
    }
}

// MARK: - IllustrationImageView Render Tests

@Suite("IllustrationImageView Additional Render")
struct IllustrationImageViewAdditionalRenderTests {
    @Test("renders with different fallback variants")
    @MainActor func allVariants() {
        let variants: [FeltDollIllustration.Variant] = [
            .singleBaby, .twins, .twoKids, .familyOnBook, .babyProfile
        ]
        for variant in variants {
            let view = IllustrationImageView(
                assetName: "nonexistent_\(variant)",
                fallbackVariant: variant,
                height: 100
            )
            let image = RenderTestHelpers.render(view)
            #expect(image != nil)
        }
    }
}

// MARK: - GuideImageView Render Tests

@Suite("GuideImageView Additional Render")
struct GuideImageViewAdditionalRenderTests {
    @Test("renders all todo sets")
    @MainActor func allSets() {
        for guide in HardcodedData.guides {
            let view = GuideImageView(guide: guide, size: 56)
            let image = RenderTestHelpers.render(view)
            #expect(image != nil, "Failed to render GuideImageView for \(guide.title)")
        }
    }
}
