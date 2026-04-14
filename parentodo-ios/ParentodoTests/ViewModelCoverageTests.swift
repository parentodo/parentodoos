import Testing
import Foundation
@testable import Parentodo

// MARK: - HomeViewModel Tests

@Suite("HomeViewModel")
struct HomeViewModelTests {
    @Test("nonRescheduleCategories excludes reschedule")
    @MainActor func nonRescheduleCategories() {
        #expect(!HomeViewModel.nonRescheduleCategories.contains(.reschedule))
        #expect(HomeViewModel.nonRescheduleCategories.count == TimeCategory.allCases.count - 1)
    }
}

@Suite("FamilyDataStore")
struct FamilyDataStoreTests {
    @Test("init starts with empty todos")
    @MainActor func initEmpty() {
        let store = FamilyDataStore()
        #expect(store.todos.isEmpty)
    }

    @Test("rescheduleItems filters by past window_start")
    @MainActor func rescheduleItems() {
        let store = FamilyDataStore()
        store.todos = [
            makeTodo(id: "past", windowStart: "2020-01-01"),
            makeTodo(id: "future", windowStart: "2099-01-01")
        ]
        #expect(store.rescheduleItems.count == 1)
        #expect(store.rescheduleItems.first?.id == "past")
    }

    @Test("ongoing window containing today is classified as today, not rescheduled")
    @MainActor func ongoingWindowUsesTodayCategory() {
        let store = FamilyDataStore()
        let threeDaysAgo = Calendar.current.date(byAdding: .day, value: -3, to: Date())!.isoDateString
        let threeDaysOut = Calendar.current.date(byAdding: .day, value: 3, to: Date())!.isoDateString
        store.todos = [
            Todo(
                id: "ongoing",
                guideId: "g1",
                guideItemId: "gi1",
                title: "Ongoing",
                assignedMemberId: "m1",
                scheduleRule: nil,
                userDeltaDays: 0,
                sortOrder: 1,
                windowStart: threeDaysAgo,
                windowEnd: threeDaysOut,
                precision: .week,
                dueAt: nil,
                memo: nil,
                status: .open,
                completedAt: nil,
                taskType: .annualCalendarEvent,
                createdAt: nil
            )
        ]
        #expect(store.rescheduleItems.isEmpty)
        #expect(store.todosFor(.today).map(\.id) == ["ongoing"])
    }

    @Test("todosFor filters by computed TimeCategory")
    @MainActor func todosForCategory() {
        let store = FamilyDataStore()
        let today = Date().isoDateString
        store.todos = [makeTodo(id: "today", windowStart: today)]
        let todayItems = store.todosFor(.today)
        #expect(todayItems.count == 1)
    }

    @Test("toggleTodo flips status")
    @MainActor func toggleTodo() {
        let mock = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: mock)
        store.todos = [makeTodo(id: "t1", windowStart: Date().isoDateString)]
        store.familyId = "test-family"
        #expect(store.todos.first?.status == .open)
        store.toggleTodo("t1")
        #expect(store.todos.first?.status == .done)
    }

    @Test("toggleTodo with unknown ID does nothing")
    @MainActor func toggleUnknownId() {
        let store = FamilyDataStore()
        store.todos = [makeTodo(id: "t1", windowStart: Date().isoDateString)]
        let countBefore = store.todos.count
        store.toggleTodo("unknown")
        #expect(store.todos.count == countBefore)
    }

    @Test("completionPercentage and counts are correct")
    @MainActor func completionStats() {
        let store = FamilyDataStore()
        store.todos = [
            makeTodo(id: "open1", windowStart: "2099-01-01", status: .open),
            makeTodo(id: "done1", windowStart: "2099-01-02", status: .done),
            makeTodo(id: "deleted1", windowStart: "2099-01-03", status: .deleted)
        ]
        #expect(store.totalCount == 2)
        #expect(store.completedCount == 1)
        #expect(store.deletedCount == 1)
        #expect(store.completionPercentage == 50)
    }

    private func makeTodo(id: String, windowStart: String, status: TodoStatus = .open) -> Todo {
        Todo(
            id: id, guideId: nil, guideItemId: nil,
            title: "Test \(id)", assignedMemberId: "m1",
            scheduleRule: nil, userDeltaDays: 0, sortOrder: 1,
            windowStart: windowStart, windowEnd: windowStart,
            precision: .day, dueAt: nil, memo: nil,
            status: status, completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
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

    @Test("completionRatio equals completedTodos / totalTodos")
    @MainActor func ratioMatchesPercentage() {
        let vm = StatusViewModel()
        #expect(vm.completionRatio == Double(HardcodedData.completedTodos) / Double(HardcodedData.totalTodos))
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
            familyDataStore: FamilyDataStore(todoRepo: MockTodoRepository()),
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
