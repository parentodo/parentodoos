import Foundation

extension FamilyDataStore {
    // MARK: - Shift Planning

    func plannedShiftRows(
        target: Todo,
        offset: DateComponents,
        mode: TodoShiftMode,
        today: String
    ) throws -> [Todo] {
        try ScheduleShiftService.plannedMove(
            shiftPlanContext(target: target, today: today),
            offset: offset,
            mode: mode
        )
    }

    func moveFeasibility(
        todo: Todo,
        offset: DateComponents,
        mode: TodoShiftMode,
        today: String
    ) -> ShiftFeasibility {
        ScheduleShiftService.moveFeasibility(
            shiftPlanContext(target: todo, today: today),
            offset: offset,
            mode: mode
        )
    }

    func stepperMoveIsApplicable(todo: Todo, offset: DateComponents, today: String) -> Bool {
        ScheduleShiftService.stepperFeasibility(
            shiftPlanContext(target: todo, today: today),
            offset: offset,
            calendar: Calendar.gregorian(matching: calendar())
        ) == .applicable
    }

    func customMoveFeasibility(todo: Todo, targetDate: Date, today: String) -> ShiftFeasibility {
        ScheduleShiftService.customFeasibility(
            target: todo,
            newStartDate: targetDate.isoDateString,
            today: today
        )
    }

    func customShiftEndsOnOrAfterToday(todo: Todo, targetStart: Date, today: String) throws -> Bool {
        let row = try ScheduleShiftService.shiftCustomTodo(
            target: todo,
            newStartDate: targetStart.isoDateString
        )
        return ShiftFeasibility.evaluate([row], today: today) == .applicable
    }

    private func shiftPlanContext(target: Todo, today: String) -> ShiftPlanContext {
        ShiftPlanContext(
            target: target,
            allTodos: todos,
            anchorDates: scheduleAnchorDates(for: todos),
            today: today
        )
    }
}
