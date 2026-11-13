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

    /// The sheet is 393 pt wide with 24 pt margins, so a row gets 345 pt.
    /// The label column flexes and wraps; the stepper buttons keep their 44 pt targets.
    @Test("stepper rows keep the full label at large Dynamic Type")
    @MainActor func stepperRowsKeepFullLabel() {
        let rowWidth: CGFloat = 393 - 2 * DSSpacing.screenMarginFrame
        let chrome = 2 * DSSpacing.gapSm
            + 2 * OnboardingLayout.touchTarget
            + 2 * DSSpacing.gapSm
        let labelWidth = rowWidth - chrome
        for size in [DynamicTypeSize.large, .xxLarge, .accessibility3, .accessibility5] {
            for label in ["1 day", "1 week", "1 month"] {
                let rowHeight = stepperRowHeight(label: label, size: size, width: rowWidth)
                let labelHeight = stepperLabelHeight(label: label, size: size, width: labelWidth)
                #expect(
                    rowHeight >= max(labelHeight, OnboardingLayout.touchTarget) + 2 * DSSpacing.gapXs - 0.5,
                    "\(label) clipped at \(size): row \(rowHeight), label \(labelHeight)"
                )
            }
        }
    }

    @MainActor private func stepperLabelHeight(label: String, size: DynamicTypeSize, width: CGFloat) -> CGFloat {
        let text = Text(label)
            .font(DSFont.bodyMd.swiftUIFont)
            .frame(width: width, alignment: .leading)
            .environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: text)
            .sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
            .height
    }

    @MainActor private func stepperRowHeight(label: String, size: DynamicTypeSize, width: CGFloat) -> CGFloat {
        let row = ScheduleStepperRow(id: "measure", label: label, onMinus: {}, onPlus: {})
            .environment(\.dynamicTypeSize, size)
            .frame(width: width)
        return UIHostingController(rootView: row)
            .sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
            .height
    }
}
