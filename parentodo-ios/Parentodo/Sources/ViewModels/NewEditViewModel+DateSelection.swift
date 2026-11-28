import Foundation

extension NewEditViewModel {
    struct DatePrefill {
        let chip: DateChipCategory
        let portion: MonthPortionSelection?
        let date: Date?
    }

    /// Month chip scope: first day 00:00 ... last second of the month.
    /// nil for every non-month chip.
    var monthScope: ClosedRange<Date>? {
        guard case .month(let year, let month) = selectedChip else { return nil }
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: start),
              let end = calendar.date(byAdding: .second, value: -1, to: nextMonthStart)
        else { return nil }
        return start...end
    }

    /// The day the past-window rule (SR-074) checks against. Edit mode keeps `today` from the
    /// sheet's opening for prefill matching, so it reads the store clock instead; a sheet left open
    /// past midnight then still refuses a window that ended yesterday.
    var pastCheckDay: Date {
        isEditing ? store.clock() : today
    }

    /// The civil today every past-window check and the create request use.
    var todayCivil: String {
        pastCheckDay.isoDateString(in: calendar.timeZone)
    }

    func isPortionSelectable(_ portion: MonthPortionSelection) -> Bool {
        guard case .month(let year, let month) = selectedChip else { return true }
        return DateSelection.isSelectable(
            year: year, month: month, portion: portion, calendar: calendar, today: pastCheckDay
        )
    }

    /// Picker days: the month scope from today on (SR-032). The edit of a day Todo also offers its
    /// stored day, so the picker shows the day the save keeps; another past day is refused on save.
    var datePickerRange: ClosedRange<Date>? {
        guard let scope = monthScope else { return nil }
        var first = max(scope.lowerBound, calendar.startOfDay(for: pastCheckDay))
        if let storedDay = editingStoredDay, scope.contains(storedDay) {
            first = min(first, storedDay)
        }
        return first <= scope.upperBound ? first...scope.upperBound : nil
    }

    private var editingStoredDay: Date? {
        guard let todo = editingTodo, todo.precision == .day else { return nil }
        let parts = todo.windowStart.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Picker seed: today when the chip is the current month, otherwise day 1 of that month.
    var datePickerSeedDate: Date {
        let now = Date()
        guard case .month(let year, let month) = selectedChip else { return now }
        let today = calendar.dateComponents([.year, .month], from: now)
        if today.year == year, today.month == month { return calendar.startOfDay(for: now) }
        return calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? now
    }

    var datePickerSelection: Date {
        selectedDate ?? datePickerSeedDate
    }

    var isSpecificDateSelectionIncomplete: Bool {
        selectedPortion == .specificDate && selectedDate == nil
    }

    func selectChip(_ chip: DateChipCategory) {
        selectedChip = chip
        selectedDate = nil
        showCalendarPicker = false
        selectedPortion = chip.isMonth ? .whole : nil
    }

    func selectPortion(_ portion: MonthPortionSelection) {
        selectedPortion = portion
        showCalendarPicker = portion == .specificDate
    }

    func selectSpecificDate(_ date: Date) {
        selectedDate = date
    }

    static func prefillDateSelection(
        for todo: Todo,
        today: Date,
        calendar: Calendar = .current
    ) -> DatePrefill? {
        let fixedCandidates = [
            DatePrefill(chip: .today, portion: nil, date: nil),
            DatePrefill(chip: .tomorrow, portion: nil, date: nil),
            DatePrefill(chip: .thisWeek, portion: nil, date: nil),
            DatePrefill(chip: .nextWeek, portion: nil, date: nil)
        ]
        if let fixed = fixedCandidates.first(where: {
            matches($0, todo: todo, today: today, calendar: calendar)
        }) {
            return fixed
        }

        guard let start = Date.fromISODateString(todo.windowStart) else {
            return nil
        }
        let components = calendar.dateComponents([.year, .month], from: start)
        guard let year = components.year, let month = components.month else {
            return nil
        }
        let monthChip = DateChipCategory.month(year: year, month: month)
        let monthCandidates = [
            DatePrefill(chip: monthChip, portion: .whole, date: nil),
            DatePrefill(chip: monthChip, portion: .early, date: nil),
            DatePrefill(chip: monthChip, portion: .mid, date: nil),
            DatePrefill(chip: monthChip, portion: .late, date: nil),
            DatePrefill(chip: monthChip, portion: .specificDate, date: start)
        ]
        return monthCandidates.first(where: {
            matches($0, todo: todo, today: today, calendar: calendar)
        })
    }

    private static func matches(
        _ prefill: DatePrefill,
        todo: Todo,
        today: Date,
        calendar: Calendar
    ) -> Bool {
        let resolved = DateSelection.resolve(
            chip: prefill.chip,
            portion: prefill.portion,
            selectedDate: prefill.date,
            calendar: calendar,
            today: today
        )
        return resolved.windowStart == todo.windowStart
            && resolved.windowEnd == todo.windowEnd
            && resolved.precision == todo.precision
    }
}
