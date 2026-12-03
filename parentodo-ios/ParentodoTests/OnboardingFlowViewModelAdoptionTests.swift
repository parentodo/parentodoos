import Testing
import Foundation
@testable import Parentodo

// MARK: - OnboardingFlowViewModel Adoption Tests

@Suite("OnboardingFlowViewModel Adoption")
struct OnboardingFlowViewModelAdoptionTests {
    private struct FetchFailure: Error {}

    // MARK: - alreadyInFamily on a second device

    @Test("alreadyInFamily join adopts the existing family instead of retrying")
    @MainActor func alreadyInFamilyAdoptsExistingFamily() async {
        let user = MockUserRepository()
        user.stubbedFamilyId = "existing-family"
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.alreadyInFamily
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let vm = OnboardingFlowViewModel(
            onboardingService: FamilyOnboardingService(
                familyRepository: family,
                userRepository: user,
                store: store
            ),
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
            onboardingService: FamilyOnboardingService(
                familyRepository: family,
                userRepository: user,
                store: FamilyDataStore(todoRepo: MockTodoRepository())
            ),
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
            onboardingService: FamilyOnboardingService(
                familyRepository: family,
                userRepository: user,
                store: store
            ),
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

    @Test("an adoption that cannot read the family reports the reopen action")
    @MainActor func adoptionFetchFailureReportsReopenAction() async {
        let user = MockUserRepository()
        user.stubbedFamilyId = "existing-family"
        user.stubbedFetchFamilyIdError = FetchFailure()
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.alreadyInFamily
        let vm = OnboardingFlowViewModel(
            onboardingService: FamilyOnboardingService(
                familyRepository: family,
                userRepository: user,
                store: FamilyDataStore(todoRepo: MockTodoRepository())
            ),
            inviteToken: "tok",
            inviteFamilyId: "fam"
        )

        var successCalled = false
        var crashAction: String?
        let task = vm.completeOnboarding(
            uid: "uid-b",
            onboardingState: OnboardingState(),
            onSuccess: { successCalled = true },
            onCrash: { _, action in crashAction = action }
        )
        await task?.value

        #expect(successCalled == false)
        #expect(crashAction == "reopenExistingFamily")
        #expect(vm.joinError != nil)
        #expect(vm.joinErrorIsRetryable == true)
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
