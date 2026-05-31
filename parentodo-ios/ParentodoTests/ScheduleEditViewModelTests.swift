import Testing
import Foundation
@testable import Parentodo

// MARK: - ScheduleEditViewModel Tests

@Suite("ScheduleEditViewModel")
struct ScheduleEditViewModelTests {

    // MARK: - Helpers

    @MainActor
    private func makeVM(
        guideId: String? = "guide-1",
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07"
    ) -> ScheduleEditViewModel {
        let todo = makeTodo(guideId: guideId, windowStart: windowStart, windowEnd: windowEnd)
        let store = FamilyDataStore()
        return ScheduleEditViewModel(todo: todo, store: store)
    }

    private func makeTodo(
        guideId: String? = "guide-1",
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07"
    ) -> Todo {
        Todo(
            id: "todo-1",
            guideId: guideId,
            guideItemId: guideId != nil ? "item-1" : nil,
            title: "예방접종",
            assignedMemberId: "m1",
            scheduleRule: nil,
            userDeltaDays: 0,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .open,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    // MARK: - Initial State

    @Test("initial state has zero shifts and stepperSelect step")
    @MainActor func initialState() {
        let vm = makeVM()
        #expect(vm.sheetStep == .stepperSelect)
        #expect(vm.shiftDays == 0)
        #expect(vm.shiftWeeks == 0)
        #expect(vm.shiftMonths == 0)
        #expect(vm.selectedDate == nil)
        #expect(vm.isLoading == false)
        #expect(vm.isDismissed == false)
        #expect(vm.hasStepperChanges == false)
        #expect(vm.totalDeltaDays == 0)
    }

    // MARK: - isGuideTodo

    @Test("isGuideTodo returns true for guide-based todo")
    @MainActor func isGuideTodoTrue() {
        let vm = makeVM(guideId: "guide-1")
        #expect(vm.isGuideTodo == true)
    }

    @Test("isGuideTodo returns false for custom todo")
    @MainActor func isGuideTodoFalse() {
        let vm = makeVM(guideId: nil)
        #expect(vm.isGuideTodo == false)
    }

    // MARK: - Stepper Adjustments

    @Test("adjustDays updates shiftDays and clears selectedDate")
    @MainActor func adjustDays() {
        let vm = makeVM()
        vm.selectedDate = Date()
        vm.adjustDays(3)
        #expect(vm.shiftDays == 3)
        #expect(vm.selectedDate == nil)
        #expect(vm.hasStepperChanges == true)
    }

    @Test("adjustWeeks updates shiftWeeks")
    @MainActor func adjustWeeks() {
        let vm = makeVM()
        vm.adjustWeeks(2)
        #expect(vm.shiftWeeks == 2)
        #expect(vm.totalDeltaDays == 14)
    }

    @Test("adjustMonths updates shiftMonths")
    @MainActor func adjustMonths() {
        let vm = makeVM()
        vm.adjustMonths(1)
        #expect(vm.shiftMonths == 1)
        #expect(vm.hasStepperChanges == true)
    }

    @Test("negative adjustments work")
    @MainActor func negativeAdjustments() {
        let vm = makeVM()
        vm.adjustDays(-5)
        #expect(vm.shiftDays == -5)
        #expect(vm.totalDeltaDays == -5)
    }

    @Test("combined adjustments accumulate")
    @MainActor func combinedAdjustments() {
        let vm = makeVM()
        vm.adjustWeeks(1)
        vm.adjustDays(3)
        #expect(vm.totalDeltaDays == 10) // 7 + 3
    }

    // MARK: - resetShift

    @Test("resetShift clears all stepper values and selectedDate")
    @MainActor func resetShift() {
        let vm = makeVM()
        vm.adjustDays(5)
        vm.adjustWeeks(2)
        vm.adjustMonths(1)
        vm.selectedDate = Date()

        vm.resetShift()

        #expect(vm.shiftDays == 0)
        #expect(vm.shiftWeeks == 0)
        #expect(vm.shiftMonths == 0)
        #expect(vm.selectedDate == nil)
        #expect(vm.hasStepperChanges == false)
    }

    // MARK: - Date Formatting

    @Test("formattedCurrentStart returns formatted date")
    @MainActor func formattedCurrentStart() {
        let vm = makeVM(windowStart: "2026-06-01", windowEnd: "2026-06-07")
        let formatted = vm.formattedCurrentStart
        #expect(!formatted.isEmpty)
    }

    @Test("formattedShiftedStart reflects adjustment")
    @MainActor func formattedShiftedStart() {
        let vm = makeVM(windowStart: "2026-06-01", windowEnd: "2026-06-07")
        let before = vm.formattedShiftedStart
        vm.adjustDays(7)
        let after = vm.formattedShiftedStart
        #expect(before != after)
    }

    // MARK: - deltaDescription

    @Test("deltaDescription for days")
    @MainActor func deltaDescriptionDays() {
        let vm = makeVM()
        vm.adjustDays(3)
        #expect(vm.deltaDescription.contains("3일"))
        #expect(vm.deltaDescription.contains("미룹니다"))
    }

    @Test("deltaDescription for negative days")
    @MainActor func deltaDescriptionNegativeDays() {
        let vm = makeVM()
        vm.adjustDays(-2)
        #expect(vm.deltaDescription.contains("2일"))
        #expect(vm.deltaDescription.contains("앞당깁니다"))
    }

    @Test("deltaDescription for 1 day shows 하루")
    @MainActor func deltaDescriptionOneDay() {
        let vm = makeVM()
        vm.adjustDays(1)
        #expect(vm.deltaDescription.contains("하루"))
    }

    @Test("deltaDescription for weeks")
    @MainActor func deltaDescriptionWeeks() {
        let vm = makeVM()
        vm.adjustWeeks(2)
        #expect(vm.deltaDescription.contains("2주"))
    }

    @Test("deltaDescription for weeks + days")
    @MainActor func deltaDescriptionWeeksAndDays() {
        let vm = makeVM()
        vm.adjustWeeks(1)
        vm.adjustDays(3)
        // 10 days = 1주 3일
        #expect(vm.deltaDescription.contains("1주"))
        #expect(vm.deltaDescription.contains("3일"))
    }

    @Test("deltaDescription empty when no changes")
    @MainActor func deltaDescriptionEmpty() {
        let vm = makeVM()
        #expect(vm.deltaDescription == "")
    }

    // MARK: - shiftPeriodText / shiftDirectionText

    @Test("shiftPeriodText and shiftDirectionText")
    @MainActor func shiftPeriodAndDirection() {
        let vm = makeVM()

        // No delta
        #expect(vm.shiftPeriodText == "")

        // Set selectedDate to 7 days later
        let futureDate = Calendar.current.date(byAdding: .day, value: 7, to: vm.currentStartDate)!
        vm.selectedDate = futureDate
        #expect(vm.shiftPeriodText == "1주")
        #expect(vm.shiftDirectionText == "미룹니다")
    }

    // MARK: - openDatePicker

    @Test("openDatePicker switches to datePicker step and sets initial date")
    @MainActor func openDatePicker() {
        let vm = makeVM()
        vm.openDatePicker()
        #expect(vm.sheetStep == .datePicker)
        #expect(vm.selectedDate != nil)
    }

    // MARK: - confirmDateSelection

    @Test("confirmDateSelection dismisses when delta is zero")
    @MainActor func confirmDateSelectionZeroDelta() {
        let vm = makeVM()
        vm.confirmDateSelection()
        #expect(vm.isDismissed == true)
    }

    @Test("confirmDateSelection goes to shiftModeSelect for guide todo")
    @MainActor func confirmDateSelectionGuideTodo() {
        let vm = makeVM(guideId: "guide-1")
        vm.adjustDays(3)
        vm.confirmDateSelection()
        #expect(vm.sheetStep == .shiftModeSelect)
        #expect(vm.isDismissed == false)
    }

    @Test("confirmDateSelection executes immediately for custom todo")
    @MainActor func confirmDateSelectionCustomTodo() async throws {
        let vm = makeVM(guideId: nil)
        vm.adjustDays(3)
        vm.confirmDateSelection()
        // Custom todos trigger executeCustomShift via Task — isDismissed may be set async
        // Just verify it didn't go to shiftModeSelect
        #expect(vm.sheetStep != .shiftModeSelect)
    }

    // MARK: - shiftConfirmText

    @Test("shiftConfirmText includes todo title and direction")
    @MainActor func shiftConfirmText() {
        let vm = makeVM()
        vm.adjustDays(7)
        let text = vm.shiftConfirmText
        #expect(text.contains("예방접종"))
        #expect(text.contains("미룹니다") || text.contains("미룰까요?"))
    }

    // MARK: - Korean Particle (을/를)

    @Test("shiftConfirmText uses correct Korean particle")
    @MainActor func koreanParticle() {
        // "예방접종" ends with 종 (has 받침) → 을
        let vm = makeVM()
        vm.adjustDays(1)
        #expect(vm.shiftConfirmText.contains("을"))
    }

    // MARK: - Live Snapshot Regression (Critical #2 — stale Todo double-shift)

    /// Regression: while the reschedule sheet was open, a Firestore listener
    /// updated `store.todos` so the underlying windowStart moved from A to A'.
    /// executeShift must rebase the stepper delta onto the LIVE windowStart,
    /// so the user's "+2 days" intent produces A' + 2 (not A + 2, which would
    /// silently undo the concurrent update).
    @Test("executeShift rebases stepper delta on live store snapshot")
    @MainActor func executeShiftUsesLiveLookupNotStaleSnapshot() async {
        // Seed store with todo A at 2026-06-01 (guide todo — solo shift requires guideId)
        let snapshot = makeTodo(guideId: "guide-1", windowStart: "2026-06-01", windowEnd: "2026-06-07")
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        store.familyId = "fam-1"
        store.todos = [snapshot]

        // Sheet opens with snapshot A
        let vm = ScheduleEditViewModel(todo: snapshot, store: store)

        // Firestore listener pushes A' (A shifted by +1 day) while sheet is open
        var aPrime = snapshot
        aPrime.windowStart = "2026-06-02"
        aPrime.windowEnd = "2026-06-08"
        store.todos = [aPrime]

        // User picks "+2 days" via stepper and confirms with .soloRelative
        vm.adjustDays(2)
        await vm.executeShift(mode: .soloRelative)

        // Expected final: A' + 2 = 2026-06-04 (not A + 2 = 2026-06-03)
        #expect(store.todos.first?.windowStart == "2026-06-04")
        #expect(vm.isDismissed == true)
    }
}
