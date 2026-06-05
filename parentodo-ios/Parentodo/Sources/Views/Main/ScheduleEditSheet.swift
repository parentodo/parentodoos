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

            // 현재 날짜 표시
            currentDateDisplay

            // 3-row stepper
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

            // 상세 지정 / 초기화 버튼
            HStack(spacing: 12) {
                Button {
                    viewModel.openDatePicker()
                } label: {
                    Text(AppStrings.localized("schedule.action.detail", defaultValue: "Choose date"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                if viewModel.hasStepperChanges {
                    Button {
                        viewModel.resetShift()
                    } label: {
                        Text(AppStrings.localized("app.action.reset", defaultValue: "Reset"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.gray)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                            )
                    }
                }

                Spacer()
            }

            // 취소/확인 buttons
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
        VStack(spacing: 4) {
            Text(AppStrings.localized("schedule.current", defaultValue: "Current"))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.gray)
            Text("\(viewModel.formattedCurrentStart) ~ \(viewModel.formattedCurrentEnd)")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.gray.opacity(0.08))
        )
    }

    // MARK: - Shifted Date Preview

    private var shiftedDatePreview: some View {
        VStack(spacing: 4) {
            Text("\(viewModel.formattedShiftedStart) ~ \(viewModel.formattedShiftedEnd)")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.primary)
            Text(viewModel.deltaDescription)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.blue.opacity(0.08))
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

            Button(action: onMinus) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.gray.opacity(0.1))
                    )
            }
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

            Button(action: onPlus) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.gray.opacity(0.1))
                    )
            }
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
                    get: { viewModel.selectedDate ?? Date() },
                    set: { viewModel.normalizeDatePickerSelection($0) }
                ),
                in: Date()...,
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

            // Timeline diagram placeholder (의미 전달용)
            timelineDiagram

            // Confirmation text
            Text(viewModel.shiftConfirmText)
                .font(.system(size: 15))
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)

            errorText

            Spacer()

            // Shift mode selection buttons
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

    // MARK: - Shift Mode Button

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
