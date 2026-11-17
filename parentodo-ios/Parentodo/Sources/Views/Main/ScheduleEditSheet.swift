import Combine
import SwiftUI

/// Multi-step 시트: Step 1(Stepper 선택) → Step 1b(DatePicker) → Step 2(shift 모드 선택).
struct ScheduleEditSheet: View {
    @State private var viewModel: ScheduleEditViewModel
    @State private var fittedHeight: CGFloat = 0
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
            // Home regroups on the same notifications; the day change is posted off the main thread.
            .onReceive(
                Publishers.MergeMany(
                    FamilyDataStore.timeEnvironmentChanges.map { NotificationCenter.default.publisher(for: $0) }
                )
                .receive(on: DispatchQueue.main)
            ) { _ in
                viewModel.civilDayMayHaveChanged()
            }
            .onPreferenceChange(ScheduleEditFittedHeightKey.self) { height in
                // A new step starts unmeasured; keep the last height until it reports.
                if height > 0, abs(height - fittedHeight) >= 1 { fittedHeight = height }
            }
            .presentationDetents(fittedHeight > 0 ? [.height(fittedHeight)] : [.large])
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
            title: AppStrings.guides("schedule.title.edit", defaultValue: "Edit Schedule"),
            actions: actions(confirm: viewModel.confirmDateSelection, availability: stepperAvailability),
            errorMessage: viewModel.errorMessage
        ) {
            ScheduleStepperContent(viewModel: viewModel)
        }
    }

    private var datePickerStep: some View {
        ScheduleEditStepScaffold(
            title: AppStrings.guides("schedule.title.calendar", defaultValue: "Calendar & Time"),
            actions: actions(
                confirm: viewModel.confirmDateSelection,
                availability: viewModel.selectedDate != nil && isReady ? .enabled : .disabled()
            ),
            errorMessage: viewModel.errorMessage
        ) {
            ScheduleDatePickerContent(viewModel: viewModel)
        }
    }

    private var shiftStep: some View {
        ScheduleEditStepScaffold(
            title: ScheduleEditStrings.text("schedule.edit.title.shift", defaultValue: "What moves"),
            actions: actions(confirm: executeSelectedShift, availability: shiftAvailability),
            errorMessage: viewModel.errorMessage
        ) {
            VStack(spacing: DSSpacing.space12) {
                shiftModeOption(.soloRelative)
                shiftModeOption(.soloPinned)
                shiftModeOption(.withChain)
            }
        }
        .disabled(viewModel.isLoading)
        .overlay {
            if viewModel.isLoading {
                ProgressView()
            }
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
        .disabled(!viewModel.canApply(mode))
    }

    /// Cancel or Back is the grey secondary and Confirm the pink primary, as on every other sheet.
    private func actions(
        confirm: @escaping @MainActor () -> Void,
        availability: DSActionAvailability
    ) -> [DSRoleAction] {
        let isFirstStep = viewModel.sheetStep == .stepperSelect
        let exitTitle = isFirstStep
            ? AppStrings.common("app.action.cancel", defaultValue: "Cancel")
            : AppStrings.common("app.action.back", defaultValue: "Back")
        return [
            DSRoleAction(.secondary, DSAction(exitTitle, accessibilityIdentifier: "schedule-edit-dismiss") {
                exitStep()
            }),
            DSRoleAction(
                .primary,
                DSAction(
                    AppStrings.common("app.action.confirm", defaultValue: "Confirm"),
                    accessibilityIdentifier: "schedule-edit-confirm",
                    perform: confirm
                ),
                availability: availability
            )
        ]
    }

    private var isReady: Bool { viewModel.mutationReadiness.isReady }

    private var stepperAvailability: DSActionAvailability {
        guard viewModel.hasStepperChanges else { return .disabled() }
        guard viewModel.canConfirmStepperMove else { return .disabled(reason: invalidTargetReason) }
        return isReady ? .enabled : .disabled()
    }

    private var shiftAvailability: DSActionAvailability {
        guard let mode = viewModel.selectedShiftMode, isReady else { return .disabled() }
        return viewModel.canApply(mode) ? .enabled : .disabled(reason: invalidTargetReason)
    }

    private var invalidTargetReason: String {
        AppStrings.guides("schedule.error.invalid_target_date", defaultValue: "The selected schedule date is invalid.")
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
