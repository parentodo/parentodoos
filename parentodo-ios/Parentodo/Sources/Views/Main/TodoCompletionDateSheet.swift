import SwiftUI

struct TodoCompletionDateSheet: View {
    let todoTitle: String
    let store: FamilyDataStore
    let onCancel: @MainActor () -> Void
    let onSave: (String?) -> Void

    @State private var selectedDate: Date
    @State private var omitsDate = false

    init(
        todoTitle: String,
        store: FamilyDataStore,
        onCancel: @escaping @MainActor () -> Void,
        onSave: @escaping (String?) -> Void
    ) {
        self.todoTitle = todoTitle
        self.store = store
        self.onCancel = onCancel
        self.onSave = onSave
        _selectedDate = State(initialValue: store.completionDateCeiling())
    }

    var body: some View {
        DSBottomSheet(actions: [
            DSRoleAction(.secondary, DSAction(
                AppStrings.common("app.action.cancel", defaultValue: "Cancel"),
                accessibilityIdentifier: "todo-completion-date-cancel",
                perform: onCancel
            )),
            DSRoleAction(.primary, DSAction(
                AppStrings.common("app.action.save", defaultValue: "Save"),
                accessibilityIdentifier: "todo-completion-date-save",
                perform: { onSave(omitsDate ? nil : selectedCivilDate) }
            ))
        ]) {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.space20) {
                    Text(AppStrings.common("todo.completion_date.title", defaultValue: "Complete Todo"))
                        .dsText(.titleSection, ink: .heading)
                        .accessibilityAddTraits(.isHeader)
                    Text(todoTitle).dsText(.body)
                    HStack(spacing: DSSpacing.space12) {
                        Text(skipTitle).dsText(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityHidden(true)
                        Toggle(skipTitle, isOn: $omitsDate)
                            .toggleStyle(.dsSwitch)
                            .accessibilityIdentifier("todo-completion-date-skip")
                    }
                    if !omitsDate {
                        DatePicker(
                            AppStrings.common("todo.completion_date.label", defaultValue: "Actual completion date"),
                            selection: $selectedDate,
                            in: ...store.completionDateCeiling(),
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .tint(DSColor.fillPrimary)
                        .accessibilityIdentifier("todo-completion-date-picker")
                    }
                }
                .padding(.horizontal, DSSpacing.space24)
                .padding(.top, DSSpacing.space36)
                .padding(.bottom, DSSpacing.space20)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("todo-completion-date-sheet")
    }

    private var skipTitle: String {
        AppStrings.common("todo.completion_date.skip", defaultValue: "Complete without recording a date")
    }

    private var selectedCivilDate: String {
        store.completionCivilDate(for: selectedDate)
    }
}
