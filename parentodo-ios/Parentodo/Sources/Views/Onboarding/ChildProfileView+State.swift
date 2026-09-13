import SwiftUI

extension ChildProfileView {
    var currentIndex: Int {
        state.currentChildIndex
    }

    var draft: ChildProfileDraft {
        state.draft(at: currentIndex)
    }

    var validationError: ChildProfileValidationError? {
        guard attemptedSubmit else { return nil }
        return draft.validation()
    }

    var nameError: String? {
        guard validationError == .nameRequired else { return nil }
        return validationError?.message
    }

    var dateError: String? {
        guard let validationError, validationError.isDateError else { return nil }
        return validationError.message
    }

    var nameBinding: Binding<String> {
        Binding(
            get: { draft.name },
            set: { value in
                updateDraft { $0.name = value }
            }
        )
    }

    var dateBinding: Binding<Date> {
        Binding(
            get: { draft.birthDate ?? Date() },
            set: { value in
                updateDraft { $0.birthDate = value }
            }
        )
    }

    func selectionValue(isSelected: Bool) -> String {
        isSelected
            ? AppStrings.localized(
                "onboarding.selection.selected",
                defaultValue: "Selected"
            )
            : AppStrings.localized(
                "onboarding.selection.not_selected",
                defaultValue: "Not selected"
            )
    }

    func updateDraft(_ mutation: (inout ChildProfileDraft) -> Void) {
        var updated = draft
        mutation(&updated)
        state.updateDraft(updated, at: currentIndex)
    }

    func prepareDatePicker() {
        isNameFocused = false
        datePickerValue = draft.birthDate ?? Date()
        isDatePickerPresented = true
    }

    func confirmDate() {
        updateDraft { $0.birthDate = datePickerValue }
        isDatePickerPresented = false
    }

    func clearDate() {
        updateDraft { $0.birthDate = nil }
    }

    func handleNext() {
        attemptedSubmit = true
        guard let validationError = draft.validation() else {
            state.commitChildProfile(at: currentIndex)
            if currentIndex + 1 < state.totalChildrenToRegister {
                state.currentChildIndex += 1
                attemptedSubmit = false
                isNameFocused = true
            } else {
                state.step = .guideSelection
            }
            return
        }

        if validationError == .nameRequired {
            isNameFocused = true
        } else {
            prepareDatePicker()
        }
    }

    func moveBack() {
        isNameFocused = false
        if currentIndex > 0 {
            state.currentChildIndex -= 1
        } else {
            onBack()
        }
    }
}
