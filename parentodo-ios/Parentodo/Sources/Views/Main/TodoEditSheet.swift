import SwiftUI

struct TodoEditSheet: View {
    @State private var viewModel: TodoEditViewModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool

    init(todo: Todo, store: FamilyDataStore) {
        _viewModel = State(initialValue: TodoEditViewModel(todo: todo, store: store))
    }

    init(viewModel: TodoEditViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: DSSpacing.sectionGap) {
                        FormPillTextField(
                            label: AppStrings.todos("new_edit.section.title", defaultValue: "Title"),
                            text: $viewModel.title,
                            placeholder: AppStrings.todos("new_edit.placeholder.title", defaultValue: "Enter"),
                            identifier: "todo-edit-title",
                            focus: $titleFocused
                        )

                        FormPillTextEditor(
                            label: AppStrings.todos("todo.edit.section.memo", defaultValue: "Memo"),
                            text: $viewModel.memo,
                            identifier: "todo-edit-memo"
                        )

                        if let errorMessage = viewModel.errorMessage {
                            Text(errorMessage)
                                .font(.zenMaru(12, relativeTo: .callout))
                                .foregroundColor(Color.onboardingError)
                                .padding(.horizontal, DSSpacing.screenMarginFrame)
                                .accessibilityIdentifier("todo-edit-error")
                        }
                    }
                    .padding(.top, DSSpacing.gapLg)
                    .padding(.bottom, 32)
                }
                .background(Color.onboardingSurface)

                DualBottomButtons(
                    backTitle: AppStrings.common("app.action.cancel", defaultValue: "Cancel"),
                    nextTitle: AppStrings.common("app.action.save", defaultValue: "Save"),
                    backIdentifier: "todo-edit-cancel",
                    nextIdentifier: "todo-edit-save",
                    nextDisabled: viewModel.isSaveDisabled,
                    onBack: { dismiss() },
                    onNext: {
                        Task { await viewModel.save() }
                    }
                )
            }
            .accessibilityIdentifier("todo-edit-sheet")
            .background(Color.onboardingSurface)
            .navigationTitle(AppStrings.home("home.lifecycle.edit", defaultValue: "Edit"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: viewModel.isDismissed) { _, isDismissed in
            if isDismissed { dismiss() }
        }
        .presentationDetents([.large])
    }
}
