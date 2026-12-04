import Foundation

extension NewEditViewModel {
    /// Month chip scope: first day 00:00 ... last second of the month.
    /// nil for every non-month chip.
    var monthScope: ClosedRange<Date>? {
        CustomDateSelection.monthScope(chip: selectedChip, calendar: calendar)
    }

    /// The day the past-window rule (SR-074) checks against. Edit mode keeps `today` from the
    /// sheet's opening for prefill matching, so it reads the store clock instead; a sheet left open
    /// past midnight then still refuses a window that ended yesterday.
    var pastCheckDay: Date {
        isEditing ? store.clock() : today
    }

    /// The civil today every past-window check and the create request use.
    var todayCivil: String {
        CustomDateSelection.todayCivil(pastCheckDay: pastCheckDay, calendar: calendar)
    }

    func isPortionSelectable(_ portion: MonthPortionSelection) -> Bool {
        CustomDateSelection.isPortionSelectable(
            portion, chip: selectedChip, pastCheckDay: pastCheckDay, calendar: calendar
        )
    }

    /// Picker days: the month scope from today on (SR-032). The edit of a day Todo also offers its
    /// stored day, so the picker shows the day the save keeps; another past day is refused on save.
    var datePickerRange: ClosedRange<Date>? {
        CustomDateSelection.datePickerRange(
            chip: selectedChip,
            editingTodo: editingTodo,
            pastCheckDay: pastCheckDay,
            calendar: calendar
        )
    }

    /// Picker seed: today when the chip is the current month, otherwise day 1 of that month.
    var datePickerSeedDate: Date {
        CustomDateSelection.datePickerSeedDate(chip: selectedChip, now: store.clock(), calendar: calendar)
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
