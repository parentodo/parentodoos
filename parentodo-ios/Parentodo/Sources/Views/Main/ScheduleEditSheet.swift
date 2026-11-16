import SwiftUI

/// Multi-step 시트: Step 1(Stepper 선택) → Step 1b(DatePicker) → Step 2(shift 모드 선택).
struct ScheduleEditSheet: View {
    @State private var viewModel: ScheduleEditViewModel
    @State private var detent: PresentationDetent = .large
    @Environment(\.dismiss) private var dismiss

    init(todo: Todo, store: FamilyDataStore) {
        _viewModel = State(initialValue: ScheduleEditViewModel(todo: todo, store: store))
    }

    init(viewModel: ScheduleEditViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        stepContent
            .safeAreaInset(edge: .top) { readinessNotice }
            .onChange(of: viewModel.isDismissed) { _, isDismissed in
                if isDismissed { dismiss() }
            }
            .presentationDetents([.large, .medium], selection: $detent)
            .presentationBackground(DSColor.surfacePage)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch viewModel.sheetStep {
        case .stepperSelect:
            stepperStep
        case .datePicker:
            datePickerStep
        case .shiftModeSelect:
            shiftStep
        }
    }

    private var stepperStep: some View {
        ScheduleEditStepScaffold(
            title: stepTitle,
            exitTitle: exitTitle,
            confirmTitle: confirmTitle,
            confirmDisabled: !viewModel.hasStepperChanges || !viewModel.mutationReadiness.isReady,
            errorMessage: viewModel.errorMessage,
            onExit: exitStep,
            onConfirm: viewModel.confirmDateSelection,
            content: { ScheduleStepperContent(viewModel: viewModel) }
        )
    }

    private var datePickerStep: some View {
        ScheduleEditStepScaffold(
            title: stepTitle,
            exitTitle: exitTitle,
            confirmTitle: confirmTitle,
            confirmDisabled: viewModel.selectedDate == nil || !viewModel.mutationReadiness.isReady,
            errorMessage: viewModel.errorMessage,
            onExit: exitStep,
            onConfirm: viewModel.confirmDateSelection,
            content: { ScheduleDatePickerContent(viewModel: viewModel) }
        )
    }

    private var shiftStep: some View {
        ScheduleEditStepScaffold(
            title: stepTitle,
            exitTitle: exitTitle,
            confirmTitle: confirmTitle,
            confirmDisabled: viewModel.selectedShiftMode == nil || !viewModel.mutationReadiness.isReady,
            errorMessage: viewModel.errorMessage,
            onExit: exitStep,
            onConfirm: executeSelectedShift,
            content: { shiftModeContent }
        )
        .disabled(viewModel.isLoading)
        .overlay {
            if viewModel.isLoading {
                ProgressView()
            }
        }
    }

    private var shiftModeContent: some View {
        VStack(spacing: DSSpacing.space12) {
            shiftModeOption(.soloRelative)
            shiftModeOption(.soloPinned)
            shiftModeOption(.withChain)
        }
    }

    private func shiftModeOption(_ mode: ScheduleEditViewModel.ShiftMode) -> some View {
        ScheduleShiftModeOption(
            mode: mode,
            periodText: viewModel.shiftPeriodText,
            directionText: viewModel.shiftDirectionText,
            isSelected: viewModel.selectedShiftMode == mode
        ) {
            viewModel.selectedShiftMode = mode
        }
    }

    private var confirmTitle: String {
        AppStrings.common("app.action.confirm", defaultValue: "Confirm")
    }

    private var stepTitle: String {
        switch viewModel.sheetStep {
        case .stepperSelect:
            return AppStrings.guides("schedule.title.edit", defaultValue: "Edit Schedule")
        case .datePicker:
            return AppStrings.guides("schedule.title.calendar", defaultValue: "Calendar & Time")
        case .shiftModeSelect:
            return ScheduleEditStrings.text("schedule.edit.title.shift", defaultValue: "What moves")
        }
    }

    private var exitTitle: String {
        viewModel.sheetStep == .stepperSelect
            ? AppStrings.common("app.action.cancel", defaultValue: "Cancel")
            : AppStrings.common("app.action.back", defaultValue: "Back")
    }

    private func exitStep() {
        if viewModel.sheetStep == .stepperSelect {
            dismiss()
        } else {
            viewModel.sheetStep = .stepperSelect
        }
    }

    @ViewBuilder
    private var readinessNotice: some View {
        switch viewModel.mutationReadiness {
        case .ready:
            EmptyView()
        case .saving:
            ProgressView(AppStrings.common("todo.saving", defaultValue: "Saving…"))
                .tint(DSColor.fillPrimary)
        case .unavailable:
            Text(AppStrings.common(
                "todo.unavailable", defaultValue: "This Todo is no longer available. You can close this sheet."
            ))
            .dsText(.bodySmall, ink: .accent)
            .padding(DSSpacing.space16)
        }
    }

    private func executeSelectedShift() {
        guard viewModel.mutationReadiness.isReady, let mode = viewModel.selectedShiftMode else { return }
        Task { await viewModel.executeShift(mode: mode) }
    }
}
