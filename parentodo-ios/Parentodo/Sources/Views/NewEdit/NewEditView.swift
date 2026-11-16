import SwiftUI

struct NewEditView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    @State private var viewModel: NewEditViewModel

    init(store: FamilyDataStore, todo: Todo? = nil) {
        _viewModel = State(
            initialValue: todo.map { NewEditViewModel(store: store, todo: $0) }
                ?? NewEditViewModel(store: store)
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: DSSpacing.space28) {
                        titleSection
                        if viewModel.isEditing {
                            DSTextField(
                                .titled(AppStrings.todos("todo.edit.section.memo", defaultValue: "Memo")),
                                text: $viewModel.memo,
                                lines: .multiple,
                                accessibilityIdentifier: "todo-edit-memo"
                            )
                            .padding(.horizontal, DSSpacing.space24)
                        }
                        if viewModel.scheduleLocked {
                            lockedScheduleRow
                        } else {
                            NewEditDateTimeSection(viewModel: viewModel)
                        }
                        if !viewModel.isEditing {
                            // A custom todo carries no guide, so the picker has nothing to set here.
                            NewEditGuideSection(viewModel: viewModel)
                        }
                        NewEditSubjectSection(viewModel: viewModel)
                    }
                    .padding(.top, DSSpacing.space16)
                    .padding(.bottom, DSSpacing.space32)
                }
                .background(DSColor.surfacePage)

                DualBottomButtons(
                    backTitle: AppStrings.common("app.action.cancel", defaultValue: "Cancel"),
                    nextTitle: AppStrings.common("app.action.save", defaultValue: "Save"),
                    nextDisabled: !viewModel.canSave || viewModel.isSaving,
                    onBack: { dismiss() },
                    onNext: handleSave
                )
            }
            .navigationTitle(
                viewModel.isEditing
                    ? AppStrings.home("home.lifecycle.edit", defaultValue: "Edit")
                    : AppStrings.todos("new_edit.title", defaultValue: "New Todo")
            )
            .navigationBarTitleDisplayMode(.inline)
            .alert(AppStrings.common("app.alert.error", defaultValue: "Error"), isPresented: .init(
                get: { viewModel.saveError != nil },
                set: { if !$0 { viewModel.saveError = nil } }
            )) {
                Button(AppStrings.common("app.action.ok", defaultValue: "OK")) { viewModel.saveError = nil }
            } message: {
                Text(viewModel.saveError ?? "")
            }
        }
        // The day-change notification is posted off the main thread.
        .onReceive(
            NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)
        ) { _ in
            viewModel.refreshToday(Date())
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

    // MARK: - Locked schedule row

    private var lockedScheduleRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space4) {
            NewEditSectionLabel(
                title: AppStrings.todos("new_edit.section.date_time", defaultValue: "Date & Time")
            )
            Text(viewModel.lockedWindowText)
                .dsText(.body)
                .accessibilityIdentifier("new-edit-locked-schedule")
        }
        .padding(.horizontal, DSSpacing.space24)
    }

    // MARK: - Title Section

    private var titleRequiredMessage: String {
        AppStrings.todos("new_edit.error.title_required", defaultValue: "Enter a title.")
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            FormPillTextField(
                label: AppStrings.todos("new_edit.section.title", defaultValue: "Title"),
                text: $viewModel.title,
                placeholder: AppStrings.todos("new_edit.placeholder.title", defaultValue: "Enter"),
                errorMessage: viewModel.showTitleError ? titleRequiredMessage : nil,
                identifier: "new-edit-title",
                focus: $titleFocused
            )
            .onChange(of: viewModel.title) {
                if viewModel.showTitleError {
                    viewModel.showTitleError = false
                }
            }

            if viewModel.showTitleError {
                Text(titleRequiredMessage)
                    .dsText(.caption, ink: .accent)
                    .padding(.horizontal, DSSpacing.space24)
                    .accessibilityIdentifier("new-edit-title-error")
            }
        }
    }
}
