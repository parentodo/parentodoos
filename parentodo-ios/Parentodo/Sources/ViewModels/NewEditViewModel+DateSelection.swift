import Foundation

extension NewEditViewModel {
    /// Month chip scope: first day 00:00 ... last second of the month.
    /// nil for every non-month chip.
    var monthScope: ClosedRange<Date>? {
        guard case .month(let year, let month) = selectedChip else { return nil }
        let calendar = Calendar.current
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: start),
              let end = calendar.date(byAdding: .second, value: -1, to: nextMonthStart)
        else { return nil }
        return start...end
    }

    /// Picker seed: today when the chip is the current month, otherwise day 1 of that month.
    var datePickerSeedDate: Date {
        let now = Date()
        let calendar = Calendar.current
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
}
