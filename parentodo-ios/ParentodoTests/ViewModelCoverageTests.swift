import Testing
import Foundation
@testable import Parentodo

// MARK: - HomeViewModel Tests

@Suite("HomeViewModel")
struct HomeViewModelTests {
    @Test("initializes with sample todos")
    @MainActor func initWithSampleTodos() {
        let vm = HomeViewModel()
        #expect(!vm.todos.isEmpty)
    }

    @Test("nonRescheduleCategories excludes reschedule")
    @MainActor func nonRescheduleCategories() {
        #expect(!HomeViewModel.nonRescheduleCategories.contains(.reschedule))
        #expect(HomeViewModel.nonRescheduleCategories.count == TimeCategory.allCases.count - 1)
    }

    @Test("rescheduleItems filters correctly")
    @MainActor func rescheduleItems() {
        let vm = HomeViewModel()
        for item in vm.rescheduleItems {
            #expect(item.timeCategory == .reschedule)
        }
    }

    @Test("todosFor filters by category")
    @MainActor func todosForCategory() {
        let vm = HomeViewModel()
        let todayItems = vm.todosFor(.today)
        for item in todayItems {
            #expect(item.timeCategory == .today)
        }
    }

    @Test("toggleTodo flips completion state")
    @MainActor func toggleTodo() {
        let vm = HomeViewModel()
        guard let first = vm.todos.first else { return }
        let wasDone = first.isCompleted
        vm.toggleTodo(first.id)
        #expect(vm.todos.first?.isCompleted == !wasDone)
    }

    @Test("toggleTodo with unknown ID does nothing")
    @MainActor func toggleUnknownId() {
        let vm = HomeViewModel()
        let countBefore = vm.todos.count
        vm.toggleTodo(UUID())
        #expect(vm.todos.count == countBefore)
    }
}

// MARK: - StatusViewModel Tests

@Suite("StatusViewModel")
struct StatusViewModelCoverageTests {
    @Test("completionPercentage matches HardcodedData")
    @MainActor func completionPercentage() {
        let vm = StatusViewModel()
        #expect(vm.completionPercentage == HardcodedData.completionPercentage)
    }

    @Test("completionRatio is between 0 and 1")
    @MainActor func completionRatio() {
        let vm = StatusViewModel()
        #expect(vm.completionRatio >= 0.0)
        #expect(vm.completionRatio <= 1.0)
    }

    @Test("completionRatio equals completedTodos / 100")
    @MainActor func ratioMatchesPercentage() {
        let vm = StatusViewModel()
        #expect(vm.completionRatio == Double(HardcodedData.completedTodos) / 100.0)
    }
}

// MARK: - OnboardingFlowViewModel Tests

@Suite("OnboardingFlowViewModel")
struct OnboardingFlowViewModelTests {
    @MainActor
    private static func makeSUT(
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) -> OnboardingFlowViewModel {
        OnboardingFlowViewModel(
            userRepository: MockUserRepository(),
            familyRepository: MockFamilyRepository(),
            inviteToken: inviteToken,
            inviteFamilyId: inviteFamilyId
        )
    }

    @Test("initializes with default state")
    @MainActor func defaultState() {
        let vm = Self.makeSUT()
        #expect(!vm.isCreatingFamily)
        #expect(vm.joinError == nil)
        #expect(vm.codeResolvedInvite == nil)
    }

    @Test("effectiveInviteToken returns injected token")
    @MainActor func effectiveTokenFromInit() {
        let vm = Self.makeSUT(inviteToken: "test-token")
        #expect(vm.effectiveInviteToken == "test-token")
    }

    @Test("effectiveInviteToken returns nil when no token")
    @MainActor func effectiveTokenNil() {
        let vm = Self.makeSUT()
        #expect(vm.effectiveInviteToken == nil)
    }

    @Test("effectiveFamilyId returns injected family ID")
    @MainActor func effectiveFamilyIdFromInit() {
        let vm = Self.makeSUT(inviteFamilyId: "family-123")
        #expect(vm.effectiveFamilyId == "family-123")
    }

    @Test("effectiveFamilyId uses codeResolvedInvite when no init value")
    @MainActor func effectiveFamilyIdFromResolvedInvite() {
        let vm = Self.makeSUT()
        vm.codeResolvedInvite = Invite(
            token: "resolved-token",
            familyId: "resolved-family",
            shortCode: "123456",
            createdBy: "user-1",
            expiresAt: Date().addingTimeInterval(3600),
            used: false
        )
        #expect(vm.effectiveFamilyId == "resolved-family")
    }

    @Test("errorMessage returns correct strings for each InviteError")
    @MainActor func errorMessages() {
        let vm = Self.makeSUT()
        #expect(vm.errorMessage(for: .inviteExpired).contains("expired"))
        #expect(vm.errorMessage(for: .inviteAlreadyUsed).contains("used"))
        #expect(vm.errorMessage(for: .inviteNotFound).contains("not found"))
        #expect(vm.errorMessage(for: .alreadyInFamily).contains("already"))
        #expect(vm.errorMessage(for: .familyNotFound).contains("not found"))
    }

    @Test("buildChildInputs maps children correctly")
    @MainActor func buildChildInputs() {
        let vm = Self.makeSUT()
        let state = OnboardingState()
        state.children = [
            Child(name: "Test", birthday: "2024/01/15", gender: .male, avatarStyle: .toddlerBoy)
        ]
        let inputs = vm.buildChildInputs(from: state)
        #expect(inputs.count == 1)
        #expect(inputs[0].name == "Test")
        #expect(inputs[0].gender == "Boy")
    }
}

// MARK: - InviteCodeEntryViewModel Tests

@Suite("InviteCodeEntryViewModel")
struct InviteCodeEntryViewModelTests {
    @MainActor
    private static func makeSUT() -> InviteCodeEntryViewModel {
        InviteCodeEntryViewModel(familyRepository: MockFamilyRepository())
    }

    @Test("initializes with empty state")
    @MainActor func defaultState() {
        let vm = Self.makeSUT()
        #expect(vm.code.isEmpty)
        #expect(!vm.isLoading)
        #expect(vm.errorMessage == nil)
    }

    @Test("filterInput keeps only digits")
    @MainActor func filterInputDigitsOnly() {
        let vm = Self.makeSUT()
        vm.filterInput("12ab34")
        #expect(vm.code == "1234")
    }

    @Test("filterInput limits to 6 digits")
    @MainActor func filterInputMaxLength() {
        let vm = Self.makeSUT()
        vm.filterInput("12345678")
        #expect(vm.code == "123456")
    }

    @Test("filterInput clears error")
    @MainActor func filterInputClearsError() {
        let vm = Self.makeSUT()
        vm.errorMessage = "Some error"
        vm.filterInput("1")
        #expect(vm.errorMessage == nil)
    }

    @Test("isReadyToSubmit true at 6 digits")
    @MainActor func readyToSubmit() {
        let vm = Self.makeSUT()
        vm.code = "123456"
        #expect(vm.isReadyToSubmit)
    }

    @Test("isReadyToSubmit false under 6 digits")
    @MainActor func notReadyToSubmit() {
        let vm = Self.makeSUT()
        vm.code = "12345"
        #expect(!vm.isReadyToSubmit)
    }
}

// MARK: - SettingViewModel Invite Tests

@Suite("SettingViewModel Invite")
struct SettingViewModelInviteTests {
    @Test("initial invite state is clean")
    @MainActor func initialState() {
        let auth = MockAuthRepository()
        let appState = AppState()
        let vm = SettingViewModel(authRepository: auth, appState: appState)
        #expect(!vm.isCreatingInvite)
        #expect(vm.inviteURL == nil)
        #expect(vm.inviteError == nil)
    }
}
