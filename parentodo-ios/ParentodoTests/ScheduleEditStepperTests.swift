import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — stepper")
struct ScheduleEditStepperTests {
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

    @Test("shiftPeriodText and shiftDirectionText")
    @MainActor func shiftPeriodAndDirection() {
        let vm = makeVM()

        // No delta
        #expect(vm.shiftPeriodText == "")

        // Set selectedDate to 7 days later
        guard let currentStartDate = vm.currentStartDate,
              let futureDate = Calendar.current.date(byAdding: .day, value: 7, to: currentStartDate) else {
            Issue.record("Expected a valid current start date")
            return
        }
        vm.selectedDate = futureDate
        #expect(vm.shiftPeriodText == localizedPeriod(days: 7))
        #expect(vm.shiftDirectionText == localizedDirection(forward: true))
    }

}
