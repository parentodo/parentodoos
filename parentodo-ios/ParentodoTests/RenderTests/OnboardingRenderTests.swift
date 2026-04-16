import Testing
import SwiftUI
@testable import Parentodo

// MARK: - OnboardingFlowView Extended Render Tests

@Suite("OnboardingFlowView Extended Render")
struct OnboardingFlowViewExtendedRenderTests {

    @MainActor
    private func makeView() -> some View {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        return OnboardingFlowView(userRepository: user, familyRepository: family, familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()))
    }

    @Test("renders default onboarding")
    @MainActor func renderDefault() {
        let image = RenderTestHelpers.renderWithAppState(makeView(), flow: .onboarding)
        #expect(image != nil)
    }

    @Test("renders with invite token")
    @MainActor func renderWithInvite() {
        let view = OnboardingFlowView(
            userRepository: MockUserRepository(),
            familyRepository: MockFamilyRepository(),
            familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()),
            inviteToken: "test-token",
            inviteFamilyId: "test-fam"
        )
        let image = RenderTestHelpers.renderWithAppState(view, flow: .onboarding)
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
        let image = RenderTestHelpers.render(view)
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
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}
