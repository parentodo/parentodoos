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
                    stepperView
                case .datePicker:
                    datePickerView
                case .shiftModeSelect:
                    shiftModeView
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: viewModel.isDismissed) { _, isDismissed in
            if isDismissed { dismiss() }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Step 1: Stepper Select

    private var stepperView: some View {
        VStack(spacing: 20) {
            Text(AppStrings.localized("schedule.title.edit", defaultValue: "Edit Schedule"))
                .font(.system(size: 18, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)

            currentDateDisplay

            VStack(spacing: 12) {
                stepperRow(
                    id: "day",
                    label: AppStrings.localized("schedule.step.day", defaultValue: "1 day"),
                    onMinus: { viewModel.adjustDays(-1) },
                    onPlus: { viewModel.adjustDays(1) }
                )
                stepperRow(
                    id: "week",
                    label: AppStrings.localized("schedule.step.week", defaultValue: "1 week"),
                    onMinus: { viewModel.adjustWeeks(-1) },
                    onPlus: { viewModel.adjustWeeks(1) },
                    emphasized: true
                )
                stepperRow(
                    id: "month",
                    label: AppStrings.localized("schedule.step.month", defaultValue: "1 month"),
                    onMinus: { viewModel.adjustMonths(-1) },
                    onPlus: { viewModel.adjustMonths(1) }
                )
            }

            // 변경 후 날짜 미리보기
            if viewModel.hasStepperChanges {
                shiftedDatePreview
            }

            errorText

            Spacer()

            HStack(spacing: 12) {
                smallActionButton(
                    title: AppStrings.localized("schedule.action.detail", defaultValue: "Choose date"),
                    foregroundColor: .white,
                    background: .fill(Color.black)
                ) {
                    viewModel.openDatePicker()
                }

                if viewModel.hasStepperChanges {
                    smallActionButton(
                        title: AppStrings.localized("app.action.reset", defaultValue: "Reset"),
                        foregroundColor: .gray,
                        background: .stroke(Color.gray.opacity(0.3))
                    ) {
                        viewModel.resetShift()
                    }
                }

                Spacer()
            }

            bottomButtons(
                onCancel: { dismiss() },
                onConfirm: { viewModel.confirmDateSelection() },
                confirmDisabled: !viewModel.hasStepperChanges
            )
        }
        .padding(20)
    }

    // MARK: - Current Date Display

    private var currentDateDisplay: some View {
        ScheduleDateRangeCard(
            title: AppStrings.localized("schedule.current", defaultValue: "Current"),
            range: "\(viewModel.formattedCurrentStart) ~ \(viewModel.formattedCurrentEnd)",
            backgroundColor: Color.gray.opacity(0.08)
        )
    }

    // MARK: - Shifted Date Preview

    private var shiftedDatePreview: some View {
        ScheduleDateRangeCard(
            range: "\(viewModel.formattedShiftedStart) ~ \(viewModel.formattedShiftedEnd)",
            subtitle: viewModel.deltaDescription,
            backgroundColor: Color.blue.opacity(0.08)
        )
    }

    // MARK: - Stepper Row

    private func stepperRow(
        id: String,
        label: String,
        onMinus: @escaping () -> Void,
        onPlus: @escaping () -> Void,
        emphasized: Bool = false
    ) -> some View {
        HStack(spacing: 16) {
            Text(label)
                .font(.system(size: 16, weight: emphasized ? .bold : .medium))
                .frame(width: 40, alignment: .leading)

            Spacer()

            stepperButton(systemName: "chevron.left", action: onMinus)
            .accessibilityLabel(
                String(
                    format: AppStrings.localized(
                        "schedule.accessibility.decrease",
                        defaultValue: "Decrease %@"
                    ),
                    label
                )
            )
            .accessibilityIdentifier("schedule-edit-\(id)-minus")

            stepperButton(systemName: "chevron.right", action: onPlus)
            .accessibilityLabel(
                String(
                    format: AppStrings.localized(
                        "schedule.accessibility.increase",
                        defaultValue: "Increase %@"
                    ),
                    label
                )
            )
            .accessibilityIdentifier("schedule-edit-\(id)-plus")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(emphasized ? Color.gray.opacity(0.06) : Color.clear)
        )
    }

    // MARK: - Step 1b: Date Picker

    private var datePickerView: some View {
        VStack(spacing: 20) {
            Text(AppStrings.localized("schedule.title.calendar", defaultValue: "Calendar & Time"))
                .font(.system(size: 18, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)

            DatePicker(
                AppStrings.localized("schedule.date_picker.label", defaultValue: "Select date"),
                selection: Binding(
                    get: { viewModel.selectedDate ?? Date.now },
                    set: { viewModel.normalizeDatePickerSelection($0) }
                ),
                in: Date.now...,
                displayedComponents: [.date]
            )
            .datePickerStyle(.graphical)
            .labelsHidden()

            errorText

            Spacer()

            bottomButtons(
                onCancel: { viewModel.sheetStep = .stepperSelect },
                onConfirm: { viewModel.confirmDateSelection() },
                confirmDisabled: viewModel.selectedDate == nil
            )
        }
        .padding(20)
    }

    // MARK: - Step 2: Shift Mode Selection

    private var shiftModeView: some View {
        VStack(spacing: 20) {
            Text(AppStrings.localized("schedule.title.edit", defaultValue: "Edit Schedule"))
                .font(.system(size: 18, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)

            Spacer()

            timelineDiagram

            Text(viewModel.shiftConfirmText)
                .font(.system(size: 15))
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            errorText

            Spacer()

            VStack(spacing: 12) {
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

            bottomButtons(
                onCancel: { viewModel.sheetStep = .stepperSelect },
                onConfirm: {
                    guard let mode = viewModel.selectedShiftMode else { return }
                    Task { await viewModel.executeShift(mode: mode) }
                },
                confirmDisabled: viewModel.selectedShiftMode == nil
            )
        }
        .padding(20)
        .disabled(viewModel.isLoading)
        .overlay {
            if viewModel.isLoading {
                ProgressView()
            }
        }
    }

    // MARK: - Controls

    @ViewBuilder
    private var errorText: some View {
        if let errorMessage = viewModel.errorMessage {
            Text(errorMessage)
                .font(.system(size: 13))
                .foregroundColor(.red)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("schedule-edit-error")
        }
    }

    private func stepperButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.primary)
                .frame(width: 44, height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.gray.opacity(0.1))
                )
        }
    }

    private enum SmallActionBackground {
        case fill(Color)
        case stroke(Color)
    }

    private func smallActionButton(
        title: String,
        foregroundColor: Color,
        background: SmallActionBackground,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(foregroundColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(smallActionBackground(background))
        }
    }

    @ViewBuilder
    private func smallActionBackground(_ background: SmallActionBackground) -> some View {
        switch background {
        case .fill(let color):
            RoundedRectangle(cornerRadius: 6)
                .fill(color)
        case .stroke(let color):
            RoundedRectangle(cornerRadius: 6)
                .stroke(color, lineWidth: 1)
        }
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
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(selected ? Color.black : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(
                            selected ? Color.clear : Color.gray.opacity(0.3),
                            lineWidth: 1
                        )
                )
        }
    }

    // MARK: - Timeline Diagram (의미 전달용)

    private var timelineDiagram: some View {
        HStack(spacing: 4) {
            ForEach(0..<5, id: \.self) { i in
                Circle()
                    .fill(i == 0 ? Color.black : Color.gray.opacity(0.3))
                    .frame(width: 10, height: 10)
                if i < 4 {
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .frame(height: 2)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 40)
    }

    // MARK: - Bottom Buttons

    private func bottomButtons(
        onCancel: @escaping () -> Void,
        onConfirm: (() -> Void)?,
        confirmDisabled: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Button(action: onCancel) {
                Text(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"))
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                    )
            }

            if let onConfirm {
                Button(action: onConfirm) {
                    Text(AppStrings.localized("app.action.confirm", defaultValue: "Confirm"))
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(confirmDisabled ? .gray : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(
                                    confirmDisabled ? Color.gray.opacity(0.2) : Color.gray.opacity(0.3),
                                    lineWidth: 1
                                )
                        )
                }
                .disabled(confirmDisabled)
            }
        }
    }
}

private struct ScheduleDateRangeCard: View {
    var title: String? = nil
    let range: String
    var subtitle: String? = nil
    let backgroundColor: Color

    var body: some View {
        VStack(spacing: 4) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.gray)
            }
            Text(range)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.primary)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(backgroundColor)
        )
    }
}
