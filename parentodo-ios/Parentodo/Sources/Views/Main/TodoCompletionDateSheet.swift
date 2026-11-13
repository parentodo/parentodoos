import SwiftUI

struct TodoCompletionDateSheet: View {
    let todoTitle: String
    let onCancel: () -> Void
    let onSave: (String?) -> Void

    @State private var selectedDate = Date()
    @State private var omitsDate = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(todoTitle)
                    Toggle(
                        AppStrings.common(
                            "todo.completion_date.skip",
                            defaultValue: "Complete without recording a date"
                        ),
                        isOn: $omitsDate
                    )
                    .accessibilityIdentifier("todo-completion-date-skip")
                    if !omitsDate {
                        DatePicker(
                            AppStrings.common("todo.completion_date.label", defaultValue: "Actual completion date"),
                            selection: $selectedDate,
                            in: ...Date(),
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .accessibilityIdentifier("todo-completion-date-picker")
                    }
                }
            }
            .accessibilityIdentifier("todo-completion-date-sheet")
            .navigationTitle(
                AppStrings.common("todo.completion_date.title", defaultValue: "Complete Todo")
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppStrings.common("app.action.cancel", defaultValue: "Cancel"), action: onCancel)
                        .accessibilityIdentifier("todo-completion-date-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppStrings.common("app.action.save", defaultValue: "Save")) {
                        onSave(omitsDate ? nil : selectedCivilDate)
                    }
                    .accessibilityIdentifier("todo-completion-date-save")
                }
            }
        }
    }

    private var selectedCivilDate: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let components = calendar.dateComponents([.year, .month, .day], from: selectedDate)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}
