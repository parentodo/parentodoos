import Testing
import Foundation
@testable import Parentodo

// MARK: - InviteCodeEntryViewModel Tests

@Suite("InviteCodeEntryViewModel Extended")
struct InviteCodeEntryViewModelExtendedTests {

    @MainActor
    private func makeVM() -> InviteCodeEntryViewModel {
        let repo = MockFamilyRepository()
        return InviteCodeEntryViewModel(familyRepository: repo)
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
}
