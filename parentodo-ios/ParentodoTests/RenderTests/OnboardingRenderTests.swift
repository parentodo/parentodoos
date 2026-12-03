import Testing
import SwiftUI
@testable import Parentodo

// MARK: - OnboardingFlowView Extended Render Tests

@Suite("OnboardingFlowView Extended Render")
struct OnboardingFlowViewExtendedRenderTests {

    @MainActor
    private func makeView() -> some View {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        return OnboardingFlowView(
            onboardingService: FamilyOnboardingService(
                familyRepository: MockFamilyRepository(),
                userRepository: MockUserRepository(),
                store: store
            ),
            familyDataStore: store
        )
    }

    @Test("renders default onboarding")
    @MainActor func renderDefault() {
        let image = RenderTestHelpers.renderWithAppState(makeView(), flow: .onboarding)
        #expect(image != nil)
    }

    @Test("renders with invite token")
    @MainActor func renderWithInvite() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let view = OnboardingFlowView(
            onboardingService: FamilyOnboardingService(
                familyRepository: MockFamilyRepository(),
                userRepository: MockUserRepository(),
                store: store
            ),
            familyDataStore: store,
            inviteToken: "test-token",
            inviteFamilyId: "test-fam"
        )
        let image = RenderTestHelpers.renderWithAppState(view, flow: .onboarding)
        #expect(image != nil)
    }
}

// MARK: - Onboarding Screen Render Tests

@Suite("Onboarding Screen Render")
struct OnboardingScreenRenderTests {

    @Test("renders child count in dark mode with accessibility text size")
    @MainActor func renderChildCountAccessibility() {
        let state = OnboardingState()
        let view = ChildCountView(state: state, parentName: .constant(""), onBack: {})
            .environment(\.sizeCategory, .accessibilityExtraExtraExtraLarge)
            .preferredColorScheme(.dark)

        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("renders child profile validation state")
    @MainActor func renderChildProfileValidation() {
        let state = OnboardingState()
        state.selectChildCount(1, isTwins: false)
        var view = ChildProfileView(state: state, onBack: {})
        view.attemptedSubmit = true

        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("renders guide selection screen")
    @MainActor func renderGuideSelection() {
        let state = OnboardingState()
        state.selectChildCount(1, isTwins: false)
        state.children = [
            Child(
                name: "Avery",
                birthday: "2024/01/15",
                gender: .unknown,
                avatarStyle: .baby
            )
        ]

        let view = GuideSelectionView(
            state: state,
            guides: FamilyDataStore().guides,
            onBack: {},
            onComplete: {}
        )
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }
}

// MARK: - NewEditView Extended Render Tests

@Suite("NewEditView Extended Render")
struct NewEditViewExtendedRenderTests {

    @Test("renders NewEditView default state")
    @MainActor func renderDefault() {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(id: "m1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: Date())
        ]
        store.familyId = "fam-1"
        let view = NewEditView(store: store).environment(store)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }

    @Test("renders with multiple members")
    @MainActor func renderMultipleMembers() {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(id: "m1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: Date()),
            FamilyMemberInfo(id: "m2", name: "Aki", role: "child", gender: "Girl", isBorn: true, birthDate: Date())
        ]
        store.familyId = "fam-1"
        let view = NewEditView(store: store).environment(store)
        let image = RenderTestHelpers.renderHierarchy(view)
        #expect(image != nil)
    }
}
