import Testing
import SwiftUI
@testable import Parentodo

// MARK: - ScheduleEditSheet Render Tests

@Suite("ScheduleEditSheet Render")
struct ScheduleEditSheetRenderTests {

    private func makeTodo(guideId: String? = "g1") -> Todo {
        Todo(
            id: "render-todo-1",
            guideId: guideId,
            guideItemId: guideId != nil ? "gi1" : nil,
            title: "예방접종 맞기",
            assignedMemberId: "m1",
            scheduleRule: nil,
            userDeltaDays: 0,
            sortOrder: 1,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-07",
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .open,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    @Test("renders stepper select step")
    @MainActor func renderStepperSelect() {
        let vm = ScheduleEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        let view = ScheduleEditSheet(viewModel: vm)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders with stepper changes applied")
    @MainActor func renderWithStepperChanges() {
        let vm = ScheduleEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        vm.adjustDays(3)
        vm.adjustWeeks(1)
        let view = ScheduleEditSheet(viewModel: vm)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders date picker step")
    @MainActor func renderDatePicker() {
        let vm = ScheduleEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        vm.openDatePicker()
        let view = ScheduleEditSheet(viewModel: vm)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders shift mode select step for guide todo")
    @MainActor func renderShiftModeSelect() {
        let vm = ScheduleEditViewModel(todo: makeTodo(guideId: "g1"), store: FamilyDataStore())
        vm.adjustDays(7)
        vm.confirmDateSelection()
        // Should be on shiftModeSelect for guide todo
        let view = ScheduleEditSheet(viewModel: vm)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders loading state")
    @MainActor func renderLoading() {
        let vm = ScheduleEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        vm.isLoading = true
        let view = ScheduleEditSheet(viewModel: vm)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders negative shift (앞당기기)")
    @MainActor func renderNegativeShift() {
        let vm = ScheduleEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        vm.adjustWeeks(-2)
        let view = ScheduleEditSheet(viewModel: vm)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders for custom todo (no guide)")
    @MainActor func renderCustomTodo() {
        let vm = ScheduleEditViewModel(todo: makeTodo(guideId: nil), store: FamilyDataStore())
        vm.adjustDays(5)
        let view = ScheduleEditSheet(viewModel: vm)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }

    @Test("renders with month adjustment")
    @MainActor func renderMonthAdjustment() {
        let vm = ScheduleEditViewModel(todo: makeTodo(), store: FamilyDataStore())
        vm.adjustMonths(2)
        let view = ScheduleEditSheet(viewModel: vm)
        let image = RenderTestHelpers.render(view)
        #expect(image != nil)
    }
}
