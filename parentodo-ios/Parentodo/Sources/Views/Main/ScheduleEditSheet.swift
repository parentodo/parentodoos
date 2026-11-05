import SwiftUI

// MARK: - ScheduleEditSheet

/// Multi-step 시트: Step 1(Stepper 선택) → Step 1b(DatePicker) → Step 2(shift 모드 선택).
struct ScheduleEditSheet: View {
    @Bindable var viewModel: ScheduleEditViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch viewModel.sheetStep {
                case .stepperSelect:
                    ScheduleStepperContent(viewModel: viewModel, onDismiss: { dismiss() })
                case .datePicker:
                    ScheduleDatePickerContent(viewModel: viewModel)
                case .shiftModeSelect:
                    shiftModeView
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel")) { dismiss() }
                        .accessibilityIdentifier("schedule-edit-dismiss")
                }
            }
            .safeAreaInset(edge: .top) { readinessNotice }
        }
        .onChange(of: viewModel.isDismissed) { _, isDismissed in
            if isDismissed { dismiss() }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var readinessNotice: some View {
        switch viewModel.mutationReadiness {
        case .ready:
            EmptyView()
        case .saving:
            ProgressView(AppStrings.localized("todo.saving", defaultValue: "Saving…"))
        case .unavailable:
            Text(AppStrings.localized(
                "todo.unavailable", defaultValue: "This Todo is no longer available. You can close this sheet."
            ))
            .padding()
        }
    }

    private var shiftModeView: some View {
        VStack(spacing: ScheduleEditLayout.contentSpacing) {
            Text(AppStrings.localized("schedule.title.edit", defaultValue: "Edit Schedule"))
                .font(.system(size: 18, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
            ScheduleEditTimelineDiagram()
            Text(viewModel.shiftConfirmText)
                .font(.system(size: 15))
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DSSpacing.screenMarginMd)
            ScheduleEditErrorText(message: viewModel.errorMessage)
            Spacer()
            shiftModeOptions
            ScheduleEditBottomButtons(
                onCancel: { viewModel.sheetStep = .stepperSelect },
                onConfirm: executeSelectedShift,
                confirmDisabled: viewModel.selectedShiftMode == nil || !viewModel.mutationReadiness.isReady
            )
        }
        .padding(ScheduleEditLayout.contentSpacing)
        .disabled(viewModel.isLoading)
        .overlay {
            if viewModel.isLoading {
                ProgressView()
            }
        }
    }

    private var shiftModeOptions: some View {
        VStack(spacing: DSSpacing.gapMd) {
            shiftModeButton(
                label: AppStrings.localized("schedule.mode.solo_relative", defaultValue: "Move only this todo"),
                mode: .soloRelative
            )
            shiftModeButton(
                label: AppStrings.localized("schedule.mode.solo_pinned", defaultValue: "Pin only this todo"),
                mode: .soloPinned
            )
            shiftModeButton(
                label: AppStrings.localized("schedule.mode.with_chain", defaultValue: "Move following todos too"),
                mode: .withChain
            )
        }
    }

    private func executeSelectedShift() {
        guard viewModel.mutationReadiness.isReady, let mode = viewModel.selectedShiftMode else { return }
        Task { await viewModel.executeShift(mode: mode) }
    }

    private func shiftModeButton(
        label: String,
        mode: ScheduleEditViewModel.ShiftMode
    ) -> some View {
        let selected = viewModel.selectedShiftMode == mode
        return Button {
            viewModel.selectedShiftMode = mode
        } label: {
            Text(label)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(selected ? .white : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, ScheduleEditLayout.shiftModeVerticalInset)
                .background(
                    RoundedRectangle(cornerRadius: ScheduleEditLayout.choiceCornerRadius)
                        .fill(selected ? Color.black : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ScheduleEditLayout.choiceCornerRadius)
                        .stroke(
                            selected ? Color.clear : Color.gray.opacity(0.3),
                            lineWidth: 1
                        )
                )
        }
    }

}
