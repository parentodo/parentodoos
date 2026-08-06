import SwiftUI

struct TodoCompletionDateSheet: View {
    let onCancel: () -> Void
    let onSave: (String?) -> Void

    @State private var selectedDate: Date
    @State private var isDateSkipped: Bool

    init(
        selectedDate: Date = .now,
        isDateSkipped: Bool = false,
        onCancel: @escaping () -> Void,
        onSave: @escaping (String?) -> Void
    ) {
        self.onCancel = onCancel
        self.onSave = onSave
        _selectedDate = State(initialValue: selectedDate)
        _isDateSkipped = State(initialValue: isDateSkipped)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: DSSpacing.gapLg) {
                Text(AppStrings.localized("home.completion_date.title", defaultValue: "When did you complete this?"))
                    .font(.system(size: 18, weight: .bold))
                    .frame(maxWidth: .infinity, alignment: .leading)

                Toggle(
                    AppStrings.localized("home.completion_date.skip", defaultValue: "Don't add a date"),
                    isOn: $isDateSkipped
                )
                .accessibilityIdentifier("todo-completion-date-skip")

                if !isDateSkipped {
                    DatePicker(
                        AppStrings.localized("home.completion_date.date_label", defaultValue: "Completion date"),
                        selection: $selectedDate,
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .accessibilityIdentifier("todo-completion-date-picker")
                }

                Spacer()

                HStack(spacing: DSSpacing.gapMd) {
                    actionButton(
                        title: AppStrings.localized("app.action.cancel", defaultValue: "Cancel"),
                        action: onCancel
                    )
                    .accessibilityIdentifier("todo-completion-date-cancel")

                    actionButton(
                        title: AppStrings.localized("home.completion_date.save", defaultValue: "Save"),
                        action: save
                    )
                    .accessibilityIdentifier("todo-completion-date-save")
                }
            }
            .padding(DSSpacing.screenMarginMd)
            .navigationBarTitleDisplayMode(.inline)
        }
        .accessibilityIdentifier("todo-completion-date-sheet")
        .presentationDetents([.medium])
    }

    private func actionButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 18, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, DSSpacing.componentPaddingYLg)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlMd)
                        .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                )
        }
        .accessibilityLabel(title)
    }

    private func save() {
        onSave(isDateSkipped ? nil : CivilDatePolicy.format(selectedDate))
    }
}
