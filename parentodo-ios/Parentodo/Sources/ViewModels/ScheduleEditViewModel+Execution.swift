import Foundation

extension ScheduleEditViewModel {
    func executeShift(mode: ShiftMode) async {
        guard beginApply() else { return }
        guard validateDatePickerSelection() else { return abandonApply() }
        guard let shift = liveTodoAndTargetDate(
            invalidTargetMessage: invalidTargetGuidance
        ) else {
            return abandonApply()
        }

        isLoading = true
        errorMessage = nil
        guard let offset = resolvedLiveShiftOffset(
            live: shift.live,
            targetDate: shift.targetDate
        ) else {
            return abandonApply()
        }
        guard plannedRowsEndOnOrAfterToday({
            try shiftedRows(target: shift.live, offset: offset, mode: mode)
        }) else {
            return abandonApply()
        }

        await applyShift(mode: mode, offset: offset)
        finishShift()
    }

    func executeCustomShift() async {
        guard beginApply() else { return }
        guard validateDatePickerSelection() else { return abandonApply() }
        guard let shift = liveTodoAndTargetDate(
            invalidTargetMessage: invalidTargetGuidance
        ) else {
            return abandonApply()
        }

        isLoading = true
        errorMessage = nil
        guard plannedRowsEndOnOrAfterToday({
            [try ScheduleShiftService.shiftCustomTodo(target: shift.live, newStartDate: shift.targetDate.isoDateString)]
        }) else {
            return abandonApply()
        }
        await store.applyCustomShift(
            todoId: todo.id,
            newStartDate: shift.targetDate.isoDateString
        )
        finishShift()
    }

    private func beginApply() -> Bool {
        guard !isApplying, !isDismissed else { return false }
        isApplying = true
        return true
    }

    private func abandonApply() {
        isApplying = false
        isLoading = false
    }

    private func liveTodoAndTargetDate(
        invalidTargetMessage: String
    ) -> (live: Todo, targetDate: Date)? {
        guard let live = store.todos.first(where: { $0.id == todo.id }) else {
            errorMessage = AppStrings.guides(
                "schedule.error.todo_unavailable",
                defaultValue: "The selected Todo is no longer available."
            )
            return nil
        }
        guard let targetDate = liveTargetDate(live: live) else {
            setInvalidTargetErrorIfNeeded(invalidTargetMessage)
            return nil
        }
        return (live, targetDate)
    }

    private var invalidTargetGuidance: String {
        AppStrings.guides(
            "schedule.error.invalid_target_date",
            defaultValue: "The selected schedule date is invalid."
        )
    }

    /// The planner decides where every moved row lands; recomputing the target end
    /// by day span disagrees with month clamping, a Custom whole month (SR-075) and chain
    /// successors. A planner refusal (such as a Todo no longer pending) is shown before the floor.
    private func plannedRowsEndOnOrAfterToday(_ plan: () throws -> [Todo]) -> Bool {
        do {
            let rows = try plan()
            guard rows.allSatisfy({ $0.windowEnd >= today }) else {
                setInvalidTargetErrorIfNeeded(invalidTargetGuidance)
                return false
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func liveTargetDate(live: Todo) -> Date? {
        if let selectedDate {
            return normalizedDateOnly(selectedDate)
        }
        guard hasStepperChanges else { return nil }
        guard let base = Date.fromISODateString(live.windowStart) else {
            errorMessage = AppStrings.guides(
                "schedule.error.invalid_start_date",
                defaultValue: "The current Todo has an invalid start date."
            )
            return nil
        }
        return applyStepperDelta(to: base)
    }

    private func resolvedLiveShiftOffset(
        live: Todo,
        targetDate: Date
    ) -> DateComponents? {
        do {
            return try liveShiftOffset(live: live, targetDate: targetDate)
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
            return nil
        }
    }

    func liveShiftOffset(
        live: Todo,
        targetDate: Date
    ) throws -> DateComponents {
        guard selectedDate != nil else { return stepperShiftOffset }
        return DateComponents(
            day: try ScheduleShiftService.daysBetween(
                live.windowStart,
                targetDate.isoDateString
            )
        )
    }

    private func applyShift(mode: ShiftMode, offset: DateComponents) async {
        switch mode {
        case .withChain:
            await store.applyShiftWithChain(todoId: todo.id, offset: offset)
        case .soloRelative:
            await store.applyShiftSolo(
                todoId: todo.id,
                offset: offset,
                intent: .relative
            )
        case .soloPinned:
            await store.applyShiftSolo(
                todoId: todo.id,
                offset: offset,
                intent: .pinned
            )
        }
    }

    private func finishShift() {
        isLoading = false
        if let lastError = store.lastError {
            errorMessage = lastError
            isApplying = false
            return
        }
        isDismissed = true
    }

    func validateDatePickerSelection() -> Bool {
        guard let selectedDate else { return true }
        let unsupportedFields = unsupportedDatePickerFields(in: selectedDate)
        guard !unsupportedFields.isEmpty else { return true }

        errorMessage = AppStrings.format(
            "Guides", "schedule.error.unsupported_fields",
            defaultValue: "Schedule edits support date-only changes. Unsupported fields: %@.",
            unsupportedFields.joined(separator: ", ")
        )
        isLoading = false
        isDismissed = false
        return false
    }

    func validateGuideIntervalSelection() -> Bool {
        guard let shift = liveTodoAndTargetDate(
            invalidTargetMessage: AppStrings.guides(
                "schedule.error.invalid_schedule",
                defaultValue: "The selected Todo has an invalid schedule."
            )
        ) else {
            return false
        }

        do {
            let offset = try liveShiftOffset(
                live: shift.live,
                targetDate: shift.targetDate
            )
            let changed = try shiftedRows(target: shift.live, offset: offset, mode: .soloRelative)
            guard changed.allSatisfy({ $0.windowEnd >= today }) else {
                errorMessage = invalidTargetGuidance
                isLoading = false
                isDismissed = false
                return false
            }
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
            isDismissed = false
            return false
        }
    }

    private func unsupportedDatePickerFields(in date: Date) -> [String] {
        let components = calendar.dateComponents(
            [.hour, .minute, .second, .nanosecond],
            from: date
        )
        var fields: [String] = []
        if let hour = components.hour, hour != 0, hour != 12 {
            fields.append("hour")
        }
        if let minute = components.minute, minute != 0 {
            fields.append("minute")
        }
        if let second = components.second, second != 0 {
            fields.append("second")
        }
        if let nanosecond = components.nanosecond, nanosecond != 0 {
            fields.append("nanosecond")
        }
        return fields
    }

    func validatedDeltaDays() throws -> Int {
        let targetString = resolvedTargetDate?.isoDateString ?? todo.windowStart
        return try ScheduleShiftService.daysBetween(todo.windowStart, targetString)
    }

    private func setInvalidTargetErrorIfNeeded(_ message: String) {
        if errorMessage == nil {
            errorMessage = message
        }
    }
}
