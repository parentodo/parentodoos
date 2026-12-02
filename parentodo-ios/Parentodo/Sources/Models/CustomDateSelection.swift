import Foundation

/// The New Todo sheet's date math. The ViewModel keeps the state; every date operation lands here.
enum CustomDateSelection {
    struct Selection: Equatable {
        let chip: DateChipCategory
        let portion: MonthPortionSelection?
        let selectedDate: Date?
    }

    struct Prefill: Equatable {
        let chip: DateChipCategory
        let portion: MonthPortionSelection?
        let date: Date?
    }

    /// Month chip scope: first day 00:00 ... last second of the month. nil for every non-month chip.
    static func monthScope(chip: DateChipCategory, calendar: Calendar) -> ClosedRange<Date>? {
        guard case .month(let year, let month) = chip else { return nil }
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let nextMonthStart = calendar.addingCivilMonths(1, to: start),
              let end = calendar.date(byAdding: .second, value: -1, to: nextMonthStart)
        else { return nil }
        return start...end
    }

    /// The civil today every past-window check and the create request use.
    static func todayCivil(pastCheckDay: Date, calendar: Calendar) -> String {
        pastCheckDay.isoDateString(in: calendar.timeZone)
    }

    /// SR-032: a month portion is offered only while its window still ends today or later.
    static func isPortionSelectable(
        _ portion: MonthPortionSelection,
        chip: DateChipCategory,
        pastCheckDay: Date,
        calendar: Calendar
    ) -> Bool {
        guard case .month(let year, let month) = chip else { return true }
        return DateSelection.isSelectable(
            year: year, month: month, portion: portion, calendar: calendar, today: pastCheckDay
        )
    }

    /// Picker days: the month scope from today on (SR-032). The edit of a day Todo also offers its stored day.
    static func datePickerRange(
        chip: DateChipCategory,
        editingTodo: Todo?,
        pastCheckDay: Date,
        calendar: Calendar
    ) -> ClosedRange<Date>? {
        guard let scope = monthScope(chip: chip, calendar: calendar) else { return nil }
        var first = max(scope.lowerBound, calendar.startOfDay(for: pastCheckDay))
        if let storedDay = editingStoredDay(todo: editingTodo, calendar: calendar), scope.contains(storedDay) {
            first = min(first, storedDay)
        }
        return first <= scope.upperBound ? first...scope.upperBound : nil
    }

    /// Picker seed: the current day when the chip is the current month, otherwise day 1 of that month.
    static func datePickerSeedDate(chip: DateChipCategory, now: Date, calendar: Calendar) -> Date {
        guard case .month(let year, let month) = chip else { return now }
        let today = calendar.dateComponents([.year, .month], from: now)
        if today.year == year, today.month == month { return calendar.startOfDay(for: now) }
        return calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? now
    }

    /// Chip + portion -> the Todo document's date selection.
    static func saveSelection(_ selection: Selection, calendar: Calendar) -> TodoDateSelection? {
        switch selection.chip {
        case .today:
            return TodoDateSelection(kind: .today)
        case .tomorrow:
            return TodoDateSelection(kind: .tomorrow)
        case .thisWeek:
            return TodoDateSelection(kind: .thisWeek)
        case .nextWeek:
            return TodoDateSelection(kind: .nextWeek)
        case .month(let year, let month):
            switch selection.portion {
            case .early:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .early)
            case .mid:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .mid)
            case .late:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .late)
            case .specificDate:
                guard let selectedDate = selection.selectedDate,
                      let scope = monthScope(chip: selection.chip, calendar: calendar),
                      scope.contains(selectedDate) else { return nil }
                let picked = calendar.dateComponents([.year, .month, .day], from: selectedDate)
                guard let pickedYear = picked.year, let pickedMonth = picked.month, let pickedDay = picked.day else {
                    return nil
                }
                return TodoDateSelection(
                    kind: .month, year: pickedYear, month: pickedMonth, portion: .date, day: pickedDay
                )
            case .whole, nil:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .all)
            }
        }
    }

    /// The stored window as a chip prefill, or nil when no chip matches (the sheet then locks the schedule).
    static func prefill(for todo: Todo, today: Date, calendar: Calendar) -> Prefill? {
        let fixedCandidates = [
            Prefill(chip: .today, portion: nil, date: nil),
            Prefill(chip: .tomorrow, portion: nil, date: nil),
            Prefill(chip: .thisWeek, portion: nil, date: nil),
            Prefill(chip: .nextWeek, portion: nil, date: nil)
        ]
        if let fixed = fixedCandidates.first(where: {
            matches($0, todo: todo, today: today, calendar: calendar)
        }) {
            return fixed
        }

        guard let start = todo.windowStartDate else { return nil }
        let components = calendar.dateComponents([.year, .month], from: start)
        guard let year = components.year, let month = components.month else { return nil }
        let monthChip = DateChipCategory.month(year: year, month: month)
        let monthCandidates = [
            Prefill(chip: monthChip, portion: .whole, date: nil),
            Prefill(chip: monthChip, portion: .early, date: nil),
            Prefill(chip: monthChip, portion: .mid, date: nil),
            Prefill(chip: monthChip, portion: .late, date: nil),
            Prefill(chip: monthChip, portion: .specificDate, date: start)
        ]
        return monthCandidates.first(where: {
            matches($0, todo: todo, today: today, calendar: calendar)
        })
    }

    static func weekdayIndex(of date: Date, calendar: Calendar) -> Int {
        calendar.component(.weekday, from: date) - 1
    }

    private static func editingStoredDay(todo: Todo?, calendar: Calendar) -> Date? {
        guard let todo, todo.precision == .day else { return nil }
        let parts = todo.windowStart.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func matches(_ prefill: Prefill, todo: Todo, today: Date, calendar: Calendar) -> Bool {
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

extension DateSelection.WindowKey {
    init(window: ResolvedWindow) {
        self.init(start: window.windowStart, end: window.windowEnd, precision: window.precision.rawValue)
    }
}
