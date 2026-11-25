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
              let offset = try? liveShiftOffset(live: live, targetDate: targetDate),
              let rows = try? shiftedRows(target: live, offset: offset, mode: mode) else {
            return false
        }
        return rows.allSatisfy { $0.windowEnd >= today }
    }

    func shiftedRows(target: Todo, offset: DateComponents, mode: ShiftMode) throws -> [Todo] {
        let anchorDates = store.scheduleAnchorDates(for: store.todos)
        switch mode {
        case .withChain:
            return try ScheduleShiftService.shiftWithChain(
                target: target, allTodos: store.todos, offset: offset, anchorDates: anchorDates, today: today
            )
        case .soloRelative, .soloPinned:
            return try ScheduleShiftService.shiftSolo(
                target: target, allTodos: store.todos, offset: offset,
                intent: mode == .soloPinned ? .pinned : .relative, anchorDates: anchorDates, today: today
            )
        }
    }

    /// Reads the end the Custom move writes (a whole month can stay a whole month, SR-075). Throws the move's own
    /// refusal, such as a Todo that is no longer pending (SR-045), so it is reported before the floor.
    func customWindowEndsOnOrAfterToday(live: Todo, targetStart: Date) throws -> Bool {
        let row = try ScheduleShiftService.shiftCustomTodo(target: live, newStartDate: targetStart.isoDateString)
        return row.windowEnd >= today
    }

    var today: String {
        _ = dayChangeTick
        return now().isoDateString
    }

    var liveTodo: Todo { store.todos.first { $0.id == todo.id } ?? todo }

    /// The stepper's Confirm checks a Guide Todo as "move only this Todo"; the mode step then
    /// checks each mode on its own.
    private func stepperOffsetIsApplicable(_ offset: DateComponents) -> Bool {
        let live = liveTodo
        guard isGuideTodo else {
            guard let start = Date.fromISODateString(live.windowStart),
                  let targetStart = offset.applyingAsSingleTodoOffset(to: start, calendar: calendar) else {
                return false
            }
            return (try? customWindowEndsOnOrAfterToday(live: live, targetStart: targetStart)) ?? false
        }
        guard let rows = try? shiftedRows(target: live, offset: offset, mode: .soloRelative) else { return false }
        return rows.allSatisfy { $0.windowEnd >= today }
    }

    private func isCurrentWindow(after offset: DateComponents) -> Bool {
        guard let start = currentStartDate else { return false }
        return offset.applyingAsSingleTodoOffset(to: start, calendar: calendar) == start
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
