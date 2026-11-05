import SwiftUI

struct NewEditView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    @State private var viewModel: NewEditViewModel

    init(store: FamilyDataStore) {
        _viewModel = State(
            initialValue: NewEditViewModel(store: store)
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 24) {
                        titleSection
                        NewEditGuideSection(viewModel: viewModel)
                        NewEditDateTimeSection(viewModel: viewModel)
                        NewEditSubjectSection(viewModel: viewModel)
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }
                .background(Color.parentodoBg)

                DualBottomButtons(
                    backTitle: AppStrings.localized("app.action.cancel", defaultValue: "Cancel"),
                    nextTitle: AppStrings.localized("app.action.save", defaultValue: "Save"),
                    nextDisabled: !viewModel.canSave || viewModel.isSaving,
                    onBack: { dismiss() },
                    onNext: handleSave
                )
            }
            .navigationTitle(AppStrings.localized("new_edit.title", defaultValue: "New Todo"))
            .navigationBarTitleDisplayMode(.inline)
            .alert(AppStrings.localized("app.alert.error", defaultValue: "Error"), isPresented: .init(
                get: { viewModel.saveError != nil },
                set: { if !$0 { viewModel.saveError = nil } }
            )) {
                Button(AppStrings.localized("app.action.ok", defaultValue: "OK")) { viewModel.saveError = nil }
            } message: {
                Text(viewModel.saveError ?? "")
            }
        }
    }

    private func handleSave() {
        Task {
            let result = await viewModel.validateAndSave()
            switch result {
            case .success:
                dismiss()
            case .emptyTitle:
                titleFocused = true
            case .saveFailed:
                break
            }
        }
    }

    // MARK: - Title Section

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: AppStrings.localized("new_edit.section.title", defaultValue: "Title"))

            TextField(AppStrings.localized("new_edit.placeholder.title", defaultValue: "Enter"), text: $viewModel.title)
                .parentodoFont(16)
                .foregroundColor(.primary)
                .focused($titleFocused)
                .onChange(of: viewModel.title) {
                    if viewModel.showTitleError {
                        viewModel.showTitleError = false
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            viewModel.showTitleError
                                ? Color.red
                                : Color.gray.opacity(0.3),
                            lineWidth: viewModel.showTitleError
                                ? 2 : 1
                        )
                )
                .padding(.horizontal, 24)

            if viewModel.showTitleError {
                Text(AppStrings.localized("new_edit.error.title_required", defaultValue: "Enter a title."))
                    .parentodoFont(13)
                    .foregroundColor(.red)
                    .padding(.horizontal, 24)
                    .accessibilityIdentifier("new-edit-title-error")
            }
        }
    }
}
