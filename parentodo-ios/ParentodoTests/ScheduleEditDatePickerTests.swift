import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — date picker")
struct ScheduleEditDatePickerTests {
    @Test("openDatePicker switches to datePicker step and sets initial date")
    @MainActor func openDatePicker() {
        let vm = makeVM()
        vm.openDatePicker()
        #expect(vm.sheetStep == .datePicker)
        #expect(vm.selectedDate != nil)
    }

    @Test("confirmDateSelection dismisses when delta is zero")
    @MainActor func confirmDateSelectionZeroDelta() {
        let vm = makeVM()
        vm.confirmDateSelection()
        #expect(vm.isDismissed == true)
    }

    @Test("delta uses exact Gregorian civil days across month and leap boundaries")
    @MainActor func deltaUsesCivilDateBoundaries() {
        let monthBoundary = makeVM(windowStart: "2026-01-31", windowEnd: "2026-02-01")
        monthBoundary.selectedDate = Date.fromISODateString("2026-02-02")
        #expect(monthBoundary.deltaDays == 2)

        let leapBoundary = makeVM(windowStart: "2024-02-28", windowEnd: "2024-03-01")
        leapBoundary.selectedDate = Date.fromISODateString("2024-03-01")
        #expect(leapBoundary.deltaDays == 2)
    }

    @Test("malformed civil date keeps the sheet open with a concrete error")
    @MainActor func malformedCivilDateKeepsSheetOpen() {
        let vm = makeVM(windowStart: "2026-02-30", windowEnd: "2026-03-01")
        vm.confirmDateSelection()
        #expect(vm.isDismissed == false)
        #expect(vm.errorMessage?.contains("date-only Gregorian") == true)
        #expect(vm.errorMessage?.contains("2026-02-30") == true)
    }

    @Test("reversed civil date remains a valid negative delta")
    @MainActor func reversedCivilDateIsNegativeDelta() {
        let vm = makeVM(windowStart: "2026-03-01", windowEnd: "2026-03-07")
        vm.selectedDate = Date.fromISODateString("2026-02-27")
        #expect(vm.deltaDays == -2)
    }

    @Test("confirmDateSelection goes to shiftModeSelect for guide todo")
    @MainActor func confirmDateSelectionGuideTodo() {
        let vm = makeVM(guideId: "guide-1")
        vm.adjustDays(3)
        vm.confirmDateSelection()
        #expect(vm.sheetStep == .shiftModeSelect)
        #expect(vm.isDismissed == false)
    }

    @Test("confirmDateSelection allows interval violation and selects shift mode")
    @MainActor func confirmDateSelectionAllowsIntervalViolation() {
        let previous = makeScheduleEditTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeScheduleEditTodo(
            id: "dose-2",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [previous, target]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-05-01"))
        vm.adjustDays(-14)
        vm.confirmDateSelection()

        #expect(vm.errorMessage == nil)
        #expect(vm.sheetStep == .shiftModeSelect)
        #expect(vm.isDismissed == false)
        #expect(store.todos.first { $0.id == "dose-2" }?.windowStart == "2026-06-01")
        #expect(!repo.batchUpdateCalled)
        #expect(!repo.chainShiftTransactionCalled)
    }

    @Test("confirmDateSelection executes immediately for custom todo")
    @MainActor func confirmDateSelectionCustomTodo() async throws {
        let target = makeScheduleEditTodo(guideId: nil)
        let repo = MockTodoRepository()
        repo.chainShiftTransactionResult = [
            try ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: "2026-06-04")
        ]
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-06-01"))
        vm.adjustDays(3)
        vm.confirmDateSelection()

        try await waitForRepositoryCompletion("custom shift persistence", timeout: 60) {
            repo.chainShiftTransactionCalled && !vm.isLoading
        }

        #expect(store.todos.first?.windowStart == "2026-06-04")
        #expect(store.todos.first?.windowEnd == "2026-06-10")
        #expect(repo.chainShiftTransactionCalled)
        #expect(vm.isLoading == false)
        #expect(vm.errorMessage == nil)
        #expect(vm.isDismissed == true)
    }

}
