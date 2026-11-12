import Testing
import Foundation
@testable import Parentodo

// MARK: - OnboardingFlowViewModel Tests

@Suite("OnboardingFlowViewModel Extended")
struct OnboardingFlowViewModelExtendedTests {

    @MainActor
    private func makeVM(
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) -> OnboardingFlowViewModel {
        OnboardingFlowViewModel(
            userRepository: MockUserRepository(),
            familyRepository: MockFamilyRepository(),
            familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()),
            inviteToken: inviteToken,
            inviteFamilyId: inviteFamilyId
        )
    }

    // MARK: - Initial State

    @Test("initial state has no errors and is not creating")
    @MainActor func initialState() {
        let vm = makeVM()
        #expect(vm.isCreatingFamily == false)
        #expect(vm.joinError == nil)
        #expect(vm.codeResolvedInvite == nil)
    }

    // MARK: - Effective Invite

    @Test("effectiveInviteToken returns link invite when present")
    @MainActor func effectiveInviteFromLink() {
        let vm = makeVM(inviteToken: "link-token")
        #expect(vm.effectiveInviteToken == "link-token")
    }

    @Test("effectiveInviteToken returns code invite when link is nil")
    @MainActor func effectiveInviteFromCode() {
        let vm = makeVM()
        vm.codeResolvedInvite = Invite(
            token: "code-token", familyId: "fam-1",
            shortCode: "123456", createdBy: "u1",
            expiresAt: Date(), used: false
        )
        #expect(vm.effectiveInviteToken == "code-token")
    }

    @Test("effectiveInviteToken returns nil when no invite")
    @MainActor func effectiveInviteNil() {
        let vm = makeVM()
        #expect(vm.effectiveInviteToken == nil)
    }

    @Test("effectiveFamilyId returns link familyId when present")
    @MainActor func effectiveFamilyFromLink() {
        let vm = makeVM(inviteFamilyId: "link-fam")
        #expect(vm.effectiveFamilyId == "link-fam")
    }

    @Test("effectiveFamilyId returns code familyId when link is nil")
    @MainActor func effectiveFamilyFromCode() {
        let vm = makeVM()
        vm.codeResolvedInvite = Invite(
            token: "t", familyId: "code-fam",
            shortCode: "123456", createdBy: "u1",
            expiresAt: Date(), used: false
        )
        #expect(vm.effectiveFamilyId == "code-fam")
    }

    // MARK: - buildChildInputs

    @Test("buildChildInputs converts children correctly")
    @MainActor func buildChildInputs() {
        let vm = makeVM()
        let state = OnboardingState()
        state.children = [
            Child(name: "Yu", birthday: "2023/06/15", gender: .male, avatarStyle: .toddlerBoy, isBorn: true),
            Child(name: "Aki", birthday: "2024/01/20", gender: .female, avatarStyle: .toddlerGirl, isBorn: true)
        ]

        let inputs = vm.buildChildInputs(from: state)
        #expect(inputs.count == 2)
        #expect(inputs[0].name == "Yu")
        #expect(inputs[0].gender == "Boy")
        #expect(inputs[0].isBorn == true)
        #expect(inputs[1].name == "Aki")
        #expect(inputs[1].gender == "Girl")
    }

    @Test("buildChildInputs handles unborn child")
    @MainActor func buildChildInputsUnborn() {
        let vm = makeVM()
        let state = OnboardingState()
        state.children = [
            Child(name: "Baby", birthday: "2026/09/01", gender: .unknown, avatarStyle: .baby, isBorn: false)
        ]

        let inputs = vm.buildChildInputs(from: state)
        #expect(inputs.count == 1)
        #expect(inputs[0].isBorn == false)
        #expect(inputs[0].gender == "Unknown")
    }

    // MARK: - errorMessage

    @Test("errorMessage for all InviteError cases")
    @MainActor func errorMessages() {
        let vm = makeVM()

        #expect(vm.errorMessage(for: .inviteExpired) == "This invite has expired.")
        #expect(vm.errorMessage(for: .inviteAlreadyUsed) == "This invite has already been used.")
        #expect(vm.errorMessage(for: .inviteNotFound) == "We couldn't find that invite. Check the code and try again.")
        #expect(vm.errorMessage(for: .alreadyInFamily) == "You are already in a family.")
        #expect(vm.errorMessage(for: .familyNotFound) == "We couldn't find that family. Check the invite and try again.")
    }

    // MARK: - completeOnboarding guard

    @Test("completeOnboarding does nothing when already creating")
    @MainActor func completeOnboardingGuard() {
        let vm = makeVM()
        vm.isCreatingFamily = true

        var successCalled = false
        vm.completeOnboarding(
            uid: "u1",
            onboardingState: OnboardingState(),
            onSuccess: { successCalled = true },
            onCrash: { _, _ in }
        )

        // Should not proceed
        #expect(successCalled == false)
    }

    @Test("completeOnboarding sets isCreatingFamily")
    @MainActor func completeOnboardingStartsCreating() {
        let vm = makeVM()
        let state = OnboardingState()
        state.children = [
            Child(name: "Yu", birthday: "2023/06/15", gender: .male, avatarStyle: .toddlerBoy, isBorn: true)
        ]

        vm.completeOnboarding(
            uid: "test-uid",
            onboardingState: state,
            onSuccess: {},
            onCrash: { _, _ in }
        )

        #expect(vm.isCreatingFamily == true)
    }

    @Test("completeOnboarding calls success after family and onboarded writes finish")
    @MainActor func completeOnboardingSuccessFinishesCreating() async {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        family.stubbedChildMemberIds = []
        let vm = OnboardingFlowViewModel(
            userRepository: user,
            familyRepository: family,
            familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository())
        )
        let state = OnboardingState()
        state.children = [
            Child(
                name: "Yu",
                birthday: "2023/06/15",
                gender: .male,
                avatarStyle: .toddlerBoy,
                isBorn: true
            )
        ]

        var successCalled = false
        let task = vm.completeOnboarding(
            uid: "test-uid",
            onboardingState: state,
            onSuccess: { successCalled = true },
            onCrash: { _, _ in }
        )

        await task?.value
        #expect(family.createFamilyCalled == true)
        #expect(user.setOnboardedCalled == true)
        #expect(successCalled == true)
        #expect(vm.isCreatingFamily == false)
    }

    @Test("completeOnboarding with invite sets isCreatingFamily")
    @MainActor func completeOnboardingWithInvite() {
        let vm = makeVM(inviteToken: "tok", inviteFamilyId: "fam")
        let state = OnboardingState()
        state.children = [
            Child(name: "Aki", birthday: "2024/01/01", gender: .female, avatarStyle: .toddlerGirl, isBorn: true)
        ]

        vm.completeOnboarding(
            uid: "test-uid",
            onboardingState: state,
            onSuccess: {},
            onCrash: { _, _ in }
        )

        #expect(vm.isCreatingFamily == true)
    }
    @Test("completeOnboarding prepares actor context before creating selected guides")
    @MainActor func completeOnboardingPreparesActorContext() async {
        let user = MockUserRepository()
        let family = MockFamilyRepository()
        family.stubbedFamilyId = "family-1"
        family.stubbedChildMemberIds = ["child-1"]
        let todo = MockTodoRepository()
        todo.stubbedMembers = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "test-uid"
            ),
            FamilyMemberInfo(
                id: "child-1",
                name: "Child",
                role: MemberRole.child.rawValue,
                gender: "Boy",
                isBorn: true,
                birthDate: nil
            )
        ]
        let store = FamilyDataStore(todoRepo: todo)
        let vm = OnboardingFlowViewModel(
            userRepository: user,
            familyRepository: family,
            familyDataStore: store
        )
        let state = OnboardingState()
        state.children = [
            Child(
                name: "Child",
                birthday: "2023/06/15",
                gender: .male,
                avatarStyle: .toddlerBoy,
                isBorn: true
            )
        ]
        guard let guide = GuideLoader.loadAll().first(where: {
            $0.anchorType == .birthDate || $0.anchorType == .schoolEntryDate
        }) else {
            Issue.record("Expected a born-child guide in the bundled catalog")
            return
        }
        state.selectedGuides = [guide.id]

        let task = vm.completeOnboarding(
            uid: "test-uid",
            onboardingState: state,
            onSuccess: {},
            onCrash: { _, _ in }
        )
        await task?.value

        #expect(todo.capturedActorMemberId == "parent-1")
        #expect(todo.capturedFamilyId == "family-1")
        #expect(todo.fetchMembersCallCount == 1)
    }

    // MARK: - alreadyInFamily on a second device

    @Test("alreadyInFamily join adopts the existing family instead of retrying")
    @MainActor func alreadyInFamilyAdoptsExistingFamily() async {
        let user = MockUserRepository()
        user.stubbedFamilyId = "existing-family"
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.alreadyInFamily
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let vm = OnboardingFlowViewModel(
            userRepository: user,
            familyRepository: family,
            familyDataStore: store,
            inviteToken: "tok",
            inviteFamilyId: "fam"
        )
        let state = OnboardingState()
        state.children = [
            Child(
                name: "Yu",
                birthday: "2023/06/15",
                gender: .male,
                avatarStyle: .toddlerBoy,
                isBorn: true
            )
        ]

        var successCalled = false
        let task = vm.completeOnboarding(
            uid: "uid-b",
            onboardingState: state,
            onSuccess: { successCalled = true },
            onCrash: { _, _ in }
        )
        await task?.value

        #expect(family.joinFamilyCalled == true)
        #expect(user.fetchFamilyIdCallCount == 1)
        #expect(store.familyId == "existing-family")
        #expect(user.setOnboardedCalled == true)
        #expect(successCalled == true)
        #expect(vm.joinError == nil)
        #expect(vm.isCreatingFamily == false)
    }

    @Test("alreadyInFamily without a resolvable family does not offer retry")
    @MainActor func alreadyInFamilyWithoutFamilyStopsRetry() async {
        let user = MockUserRepository()
        user.stubbedFamilyId = nil
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.alreadyInFamily
        let vm = OnboardingFlowViewModel(
            userRepository: user,
            familyRepository: family,
            familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()),
            inviteToken: "tok",
            inviteFamilyId: "fam"
        )

        var successCalled = false
        let task = vm.completeOnboarding(
            uid: "uid-b",
            onboardingState: OnboardingState(),
            onSuccess: { successCalled = true },
            onCrash: { _, _ in }
        )
        await task?.value

        #expect(successCalled == false)
        #expect(vm.joinError != nil)
        #expect(vm.joinErrorIsRetryable == false)
        #expect(vm.isCreatingFamily == false)
    }

    @Test("adoption keeps duplicate submission blocked until context preparation ends")
    @MainActor func alreadyInFamilyAdoptionBlocksDuplicateSubmit() async {
        let user = MockUserRepository()
        user.stubbedFamilyId = "existing-family"
        let gate = AdoptionGate()
        user.fetchFamilyIdGate = { await gate.hold() }
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.alreadyInFamily
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let vm = OnboardingFlowViewModel(
            userRepository: user,
            familyRepository: family,
            familyDataStore: store,
            inviteToken: "tok",
            inviteFamilyId: "fam"
        )

        var successCalled = false
        let task = vm.completeOnboarding(
            uid: "uid-b",
            onboardingState: OnboardingState(),
            onSuccess: { successCalled = true },
            onCrash: { _, _ in }
        )
        await gate.waitUntilHeld()

        #expect(vm.isCreatingFamily == true)
        #expect(successCalled == false)
        #expect(vm.completeOnboarding(
            uid: "uid-b",
            onboardingState: OnboardingState(),
            onSuccess: {},
            onCrash: { _, _ in }
        ) == nil)

        gate.release()
        await task?.value

        #expect(store.familyId == "existing-family")
        #expect(successCalled == true)
        #expect(vm.isCreatingFamily == false)
    }
}

@MainActor
private final class AdoptionGate {
    private var held = false
    private var heldWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func hold() async {
        held = true
        heldWaiter?.resume()
        heldWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
    }

    func waitUntilHeld() async {
        guard !held else { return }
        await withCheckedContinuation { heldWaiter = $0 }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}
