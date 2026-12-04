import Foundation

/// "No past schedules": a move applies only when every row it writes still ends on or after
/// today. The sheet's arrows, Confirm and mode options ask the same planner Apply runs, so a
/// control the sheet enables is never refused after the tap.
extension ScheduleEditViewModel {
    enum StepUnit: CaseIterable {
        case day, week, month
    }

    func step(_ unit: StepUnit, by value: Int) {
        switch unit {
        case .day: adjustDays(value)
        case .week: adjustWeeks(value)
        case .month: adjustMonths(value)
        }
    }

    /// A later step never ends earlier, so it stays enabled and an overdue Todo can still be
    /// walked forward; Confirm waits until the proposal is applicable.
    func canStep(_ unit: StepUnit, by value: Int) -> Bool {
        guard value < 0 else { return true }
        let offset = stepperShiftOffset.addingTodoSchedulingFields(unit.offset(value))
        return isCurrentWindow(after: offset) || stepperOffsetIsApplicable(offset)
    }

    var canConfirmStepperMove: Bool {
        hasStepperChanges && stepperOffsetIsApplicable(stepperShiftOffset)
    }

    func canApply(_ mode: ShiftMode) -> Bool {
        let live = liveTodo
        guard let targetDate = resolvedTargetDate,
              let offset = try? liveShiftOffset(live: live, targetDate: targetDate) else {
            return false
        }
        return store.moveFeasibility(
            todo: live,
            offset: offset,
            mode: mode.todoShiftMode,
            today: today
        ) == .applicable
    }

    func shiftedRows(target: Todo, offset: DateComponents, mode: ShiftMode) throws -> [Todo] {
        try store.plannedShiftRows(
            target: target,
            offset: offset,
            mode: mode.todoShiftMode,
            today: today
        )
    }

    /// Reads the end the Custom move writes (a whole month can stay a whole month, SR-075). Throws the move's own
    /// refusal, such as a Todo that is no longer pending (SR-045), so it is reported before the floor.
    func customWindowEndsOnOrAfterToday(live: Todo, targetStart: Date) throws -> Bool {
        try store.customShiftEndsOnOrAfterToday(todo: live, targetStart: targetStart, today: today)
    }

    var today: String {
        _ = dayChangeTick
        return now().isoDateString
    }

    var liveTodo: Todo { store.todos.first { $0.id == todo.id } ?? todo }

    /// The stepper's Confirm checks a Guide Todo as "move only this Todo"; the mode step then
    /// checks each mode on its own.
    private func stepperOffsetIsApplicable(_ offset: DateComponents) -> Bool {
        store.stepperMoveIsApplicable(todo: liveTodo, offset: offset, today: today)
    }

    private func isCurrentWindow(after offset: DateComponents) -> Bool {
        guard let start = currentStartDate else { return false }
        return ShiftRequestBuilder.applying(offset, to: start, calendar: calendar) == start
    }
}

private extension ScheduleEditViewModel.StepUnit {
    func offset(_ value: Int) -> DateComponents {
        switch self {
        case .day: DateComponents(day: value)
        case .week: DateComponents(weekOfYear: value)
        case .month: DateComponents(month: value)
        }
    }
}
