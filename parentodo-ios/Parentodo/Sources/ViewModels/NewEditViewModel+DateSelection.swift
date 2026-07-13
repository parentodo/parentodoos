import Foundation

extension NewEditViewModel {
    func selectChip(_ chip: DateChipCategory) {
        selectedChip = chip
        selectedPortion = nil
        selectedDate = nil
        showCalendarPicker = false
    }

    func selectPortion(_ portion: MonthPortionSelection) {
        selectedPortion = portion
        showCalendarPicker = portion == .specificDate
    }

    func selectSpecificDate(_ date: Date) {
        selectedDate = date
    }
}
