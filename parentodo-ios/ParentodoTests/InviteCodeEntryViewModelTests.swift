import Testing
import Foundation
@testable import Parentodo

// MARK: - InviteCodeEntryViewModel Tests

@Suite("InviteCodeEntryViewModel Extended")
struct InviteCodeEntryViewModelExtendedTests {

    @MainActor
    private func makeVM() -> InviteCodeEntryViewModel {
        makeVMWithRepository().0
    }

    @MainActor
    private func makeVMWithRepository() -> (InviteCodeEntryViewModel, MockFamilyRepository) {
        let repo = MockFamilyRepository()
        let service = FamilyOnboardingService(
            familyRepository: repo,
            userRepository: MockUserRepository(),
            store: FamilyDataStore(todoRepo: MockTodoRepository())
        )
        return (InviteCodeEntryViewModel(service: service), repo)
    }

    // MARK: - Initial State

    @Test("initial state has empty code and no error")
    @MainActor func initialState() {
        let vm = makeVM()
        #expect(vm.code == "")
        #expect(vm.isLoading == false)
        #expect(vm.errorMessage == nil)
        #expect(vm.isReadyToSubmit == false)
    }

    // MARK: - filterInput

    @Test("filterInput accepts numeric-only up to 6 digits")
    @MainActor func filterInputNumeric() {
        let vm = makeVM()
        let shouldSubmit = vm.filterInput("123456")
        #expect(vm.code == "" || shouldSubmit) // code set by caller or auto
        #expect(shouldSubmit == true) // 6 digits → auto-submit
    }

    @Test("filterInput strips non-numeric characters")
    @MainActor func filterInputStripsNonNumeric() {
        let vm = makeVM()
        _ = vm.filterInput("12ab34")
        #expect(vm.code == "1234")
    }

    @Test("filterInput truncates to 6 digits")
    @MainActor func filterInputTruncates() {
        let vm = makeVM()
        _ = vm.filterInput("12345678")
        #expect(vm.code == "123456")
    }

    @Test("filterInput clears error message")
    @MainActor func filterInputClearsError() {
        let vm = makeVM()
        vm.errorMessage = "Previous error"
        _ = vm.filterInput("123")
        #expect(vm.errorMessage == nil)
    }

    @Test("filterInput returns false for incomplete code")
    @MainActor func filterInputIncomplete() {
        let vm = makeVM()
        let result = vm.filterInput("12345")
        #expect(result == false)
    }

    // MARK: - isReadyToSubmit

    @Test("isReadyToSubmit true when 6 digits and not loading")
    @MainActor func readyToSubmit() {
        let vm = makeVM()
        vm.code = "123456"
        #expect(vm.isReadyToSubmit == true)
    }

    @Test("isReadyToSubmit false when loading")
    @MainActor func notReadyWhenLoading() {
        let vm = makeVM()
        vm.code = "123456"
        vm.isLoading = true
        #expect(vm.isReadyToSubmit == false)
    }

    @Test("isReadyToSubmit false when less than 6 digits")
    @MainActor func notReadyWhenShort() {
        let vm = makeVM()
        vm.code = "12345"
        #expect(vm.isReadyToSubmit == false)
    }

    // MARK: - submitCode

    @Test("submitCode does nothing when code is too short")
    @MainActor func submitCodeTooShort() {
        let vm = makeVM()
        vm.code = "123"
        var called = false
        vm.submitCode { _ in called = true }
        #expect(called == false)
        #expect(vm.isLoading == false)
    }

    @Test("submitCode does nothing when already loading")
    @MainActor func submitCodeWhileLoading() {
        let vm = makeVM()
        vm.code = "123456"
        vm.isLoading = true
        var called = false
        vm.submitCode { _ in called = true }
        // Should not trigger a new request
        #expect(called == false)
    }

    @Test("submitCode sets isLoading and clears error")
    @MainActor func submitCodeStartsLoading() {
        let vm = makeVM()
        vm.code = "123456"
        vm.errorMessage = "old error"
        vm.submitCode { _ in }
        #expect(vm.isLoading == true)
        #expect(vm.errorMessage == nil)
    }

    @Test("cancelSubmission stops loading and invalidates the lookup")
    @MainActor func cancelSubmission() {
        let vm = makeVM()
        vm.code = "123456"
        vm.submitCode { _ in }
        #expect(vm.isLoading == true)

        vm.cancelSubmission()

        #expect(vm.isLoading == false)
        #expect(vm.errorMessage == nil)
    }

    @Test("submitCode resolves the invite the service returns for the code")
    @MainActor func submitCodeResolves() async {
        let (vm, repo) = makeVMWithRepository()
        repo.stubbedInvite = Invite(
            token: "token-1",
            familyId: "family-1",
            shortCode: "123456",
            createdBy: "uid-1",
            expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
            used: false
        )
        vm.code = "123456"
        var resolved: Invite?
        vm.submitCode { resolved = $0 }
        while vm.isLoading { await Task.yield() }

        #expect(repo.capturedLookupShortCode == "123456")
        #expect(resolved?.token == "token-1")
        #expect(vm.errorMessage == nil)
    }

    @Test("submitCode shows the invalid-code message when the code resolves to nothing")
    @MainActor func submitCodeNotFound() async {
        let (vm, repo) = makeVMWithRepository()
        repo.stubbedInvite = nil
        vm.code = "123456"
        var resolved = false
        vm.submitCode { _ in resolved = true }
        while vm.isLoading { await Task.yield() }

        #expect(resolved == false)
        #expect(vm.errorMessage == AppStrings.onboarding(
            "onboarding.invite.code.error.invalid",
            defaultValue: "This code is invalid or has expired. Check it and try again."
        ))
    }

    @Test("submitCode shows the connection message when the lookup fails")
    @MainActor func submitCodeLookupFails() async {
        struct LookupFailure: Error {}
        let (vm, repo) = makeVMWithRepository()
        repo.stubbedLookupError = LookupFailure()
        vm.code = "123456"
        var resolved = false
        vm.submitCode { _ in resolved = true }
        while vm.isLoading { await Task.yield() }

        #expect(resolved == false)
        #expect(vm.errorMessage == AppStrings.onboarding(
            "onboarding.invite.code.error.network",
            defaultValue: "We couldn't check the code. Check your connection and try again."
        ))
    }
}
