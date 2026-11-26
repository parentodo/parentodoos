import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — resolved window policy")
struct ScheduleEditResolvedWindowTests {
    private let today = "2026-11-12"

    @Test("stepper window that ends before today is rejected and saves nothing")
    @MainActor func stepperPastWindowIsRejected() async throws {
        let original = makeScheduleEditTodo(
            guideId: nil,
            windowStart: "2026-11-15",
            windowEnd: "2026-11-21"
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [original]

        let vm = ScheduleEditViewModel(todo: original, store: store, now: fixedNow(today))
        vm.adjustWeeks(-2)
        #expect(vm.shiftedStartDate?.isoDateString == "2026-11-01")
        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("past window rejection", timeout: 60) {
            vm.errorMessage != nil && !vm.isLoading
        }

        #expect(vm.isDismissed == false)
        #expect(vm.isApplying == false)
        #expect(vm.errorMessage == AppStrings.guides(
            "schedule.error.invalid_target_date",
            defaultValue: "The selected schedule date is invalid."
        ))
        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.todos == [original])
    }

    @Test("calendar selection that ends before today obeys the same policy")
    @MainActor func calendarPastWindowIsRejected() throws {
        let original = makeScheduleEditTodo(
            guideId: "guide-1",
            windowStart: "2026-11-15",
            windowEnd: "2026-11-21"
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [original]

        let vm = ScheduleEditViewModel(todo: original, store: store, now: fixedNow(today))
        vm.sheetStep = .datePicker
        vm.normalizeDatePickerSelection(try makeDate(year: 2026, month: 11, day: 1, hour: 12))
        vm.confirmDateSelection()

        #expect(vm.sheetStep == .datePicker)
        #expect(vm.isDismissed == false)
        #expect(vm.errorMessage != nil)
        #expect(!repo.chainShiftTransactionCalled)
    }

    @Test("window that ends today is allowed")
    @MainActor func windowEndingTodayIsAllowed() throws {
        let original = makeScheduleEditTodo(
            guideId: "guide-1",
            windowStart: "2026-11-15",
            windowEnd: "2026-11-21"
        )
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [original]

        let vm = ScheduleEditViewModel(todo: original, store: store, now: fixedNow(today))
        vm.sheetStep = .datePicker
        vm.normalizeDatePickerSelection(try makeDate(year: 2026, month: 11, day: 6, hour: 12))
        vm.confirmDateSelection()

        #expect(vm.errorMessage == nil)
        #expect(vm.sheetStep == .shiftModeSelect)
        #expect(vm.isDismissed == false)
    }

    @Test("window that starts today is allowed")
    @MainActor func windowStartingTodayIsAllowed() async throws {
        let original = makeScheduleEditTodo(
            guideId: nil,
            windowStart: "2026-11-15",
            windowEnd: "2026-11-21"
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [original]
        repo.chainShiftTransactionResult = [
            try ScheduleShiftService.shiftCustomTodo(target: original, newStartDate: today)
        ]

        let vm = ScheduleEditViewModel(todo: original, store: store, now: fixedNow(today))
        vm.sheetStep = .datePicker
        vm.normalizeDatePickerSelection(try makeDate(year: 2026, month: 11, day: 12, hour: 12))
        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("custom shift save", timeout: 60) {
            repo.chainShiftTransactionCalled
                && store.todos.first?.windowStart == today
        }

        #expect(vm.errorMessage == nil)
        #expect(repo.chainShiftTransactionCalled)
        #expect(store.todos.first?.windowStart == today)
        #expect(store.todos.first?.windowEnd == "2026-11-18")
    }

    @Test("historical Todo rows are never rewritten by the policy")
    @MainActor func historicalRowsAreNotRewritten() async throws {
        let overdue = makeScheduleEditTodo(
            guideId: nil,
            windowStart: "2026-10-18",
            windowEnd: "2026-10-24"
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [overdue]

        let vm = ScheduleEditViewModel(todo: overdue, store: store, now: fixedNow(today))
        vm.adjustWeeks(-1)
        vm.confirmDateSelection()
        try await waitForRepositoryCompletion("historical rejection", timeout: 60) {
            vm.errorMessage != nil && !vm.isLoading
        }

        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.todos == [overdue])
        #expect(vm.isDismissed == false)
        #expect(vm.isApplying == false)
    }
}
