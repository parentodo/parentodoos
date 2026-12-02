import Foundation

extension ScheduleEditViewModel {
    func adjustDays(_ value: Int) {
        shiftDays += value
        selectedDate = nil
    }

    func adjustWeeks(_ value: Int) {
        shiftWeeks += value
        selectedDate = nil
    }

    func adjustMonths(_ value: Int) {
        shiftMonths += value
        selectedDate = nil
    }

    func resetShift() {
        shiftDays = 0
        shiftWeeks = 0
        shiftMonths = 0
        selectedDate = nil
        errorMessage = nil
    }

    func openDatePicker() {
        sheetStep = .datePicker
        if selectedDate == nil {
            selectedDate = todo.windowStartDate
        }
    }

    func confirmDateSelection() {
        guard validateDatePickerSelection() else { return }
        guard let delta = selectedDeltaDays() else { return }
        guard delta != 0 else {
            isDismissed = true
            return
        }
        continueDateSelection()
    }

    func normalizeDatePickerSelection(_ date: Date) {
        selectedDate = normalizedDateOnly(date)
        errorMessage = nil
    }

    private func selectedDeltaDays() -> Int? {
        do {
            return try validatedDeltaDays()
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
            isDismissed = false
            return nil
        }
    }

    private func continueDateSelection() {
        switch ScheduleShiftService.shiftPath(for: todo) {
        case .chooseIntent:
            guard validateGuideIntervalSelection() else { return }
            sheetStep = .shiftModeSelect
        case .directCustomMove:
            Task { await executeCustomShift() }
        }
    }
}
