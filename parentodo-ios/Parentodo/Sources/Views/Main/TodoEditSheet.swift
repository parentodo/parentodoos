import SwiftUI

struct TodoEditSheet: View {
    @State private var viewModel: TodoEditViewModel
    @Environment(\.dismiss) private var dismiss

    init(todo: Todo, store: FamilyDataStore) {
        _viewModel = State(initialValue: TodoEditViewModel(todo: todo, store: store))
    }

    init(viewModel: TodoEditViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        AppStrings.todos("new_edit.placeholder.title", defaultValue: "Enter"),
                        text: $viewModel.title
                    )
                    .accessibilityIdentifier("todo-edit-title")
                }
                Section {
                    TextEditor(text: $viewModel.memo)
                        .frame(minHeight: 120)
                        .accessibilityIdentifier("todo-edit-memo")
                }
                if let errorMessage = viewModel.errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundColor(Color.onboardingError)
                            .accessibilityIdentifier("todo-edit-error")
                    }
                }
            }
            .accessibilityIdentifier("todo-edit-sheet")
            .navigationTitle(AppStrings.home("home.lifecycle.edit", defaultValue: "Edit Todo"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppStrings.common("app.action.cancel", defaultValue: "Cancel")) { dismiss() }
                        .accessibilityIdentifier("todo-edit-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppStrings.common("app.action.save", defaultValue: "Save")) {
                        Task { await viewModel.save() }
                    }
                    .disabled(viewModel.isSaveDisabled)
                    .accessibilityIdentifier("todo-edit-save")
                }
            }
        }
        .onChange(of: viewModel.isDismissed) { _, isDismissed in
            if isDismissed { dismiss() }
        }
        .presentationDetents([.medium, .large])
    }
}
