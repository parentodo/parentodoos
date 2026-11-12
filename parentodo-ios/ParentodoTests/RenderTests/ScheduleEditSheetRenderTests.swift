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
            title: "예방접종 맞기",
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-07",
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .pending,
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

    /// The sheet is 393 pt wide with 20 pt content padding, so a row gets 353 pt.
    /// A 40 pt label column wrapped "1 week" / "1 month" onto two truncated lines;
    /// the rows must keep the full label and one common height instead.
    @Test("stepper rows keep the full label and one height at large Dynamic Type")
    @MainActor func stepperRowsKeepFullLabelAndOneHeight() {
        for size in [DynamicTypeSize.large, .xxLarge, .accessibility3] {
            let singleLineHeight = stepperRowHeight(label: "0", size: size)
            for label in ["1 day", "1 week", "1 month"] {
                #expect(
                    abs(stepperRowHeight(label: label, size: size) - singleLineHeight) < 0.5,
                    "\(label) at \(size)"
                )
            }
            // The row must leave the full label its natural width; a fixed narrow
            // column renders it clipped and makes the row narrower than this.
            let chrome = 2 * ScheduleEditLayout.smallHorizontalInset
                + 2 * ScheduleEditLayout.stepperButtonSize
                + 3 * DSSpacing.gapLg
            #expect(
                stepperRowWidth(label: "1 month", size: size)
                    >= stepperLabelWidth(label: "1 month", size: size) + chrome - 0.5,
                "label width at \(size)"
            )
            #expect(
                stepperRowWidth(label: "1 month", size: size) <= 353,
                "row still fits the sheet at \(size)"
            )
        }
    }

    @MainActor private func stepperLabelWidth(label: String, size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: Text(label)
            .parentodoFont(16, weight: .medium)
            .environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                     height: CGFloat.greatestFiniteMagnitude))
            .width
    }

    @MainActor private func stepperRowHeight(label: String, size: DynamicTypeSize) -> CGFloat {
        let row = ScheduleStepperRow(id: "measure", label: label, onMinus: {}, onPlus: {})
            .environment(\.dynamicTypeSize, size)
            .frame(width: 353)
        return UIHostingController(rootView: row)
            .sizeThatFits(in: CGSize(width: 353, height: CGFloat.greatestFiniteMagnitude))
            .height
    }

    @MainActor private func stepperRowWidth(label: String, size: DynamicTypeSize) -> CGFloat {
        let row = ScheduleStepperRow(id: "measure", label: label, onMinus: {}, onPlus: {})
            .environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: row)
            .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                     height: CGFloat.greatestFiniteMagnitude))
            .width
    }
}
