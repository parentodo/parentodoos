import SwiftUI

enum ScheduleEditLayout {
    static let contentSpacing: CGFloat = 20
    static let compactSpacing: CGFloat = 4
    static let smallHorizontalInset: CGFloat = 8
    static let compactVerticalInset: CGFloat = 4
    static let stepperLabelWidth: CGFloat = 40
    static let stepperButtonSize: CGFloat = 44
    static let smallActionVerticalInset: CGFloat = 6
    static let smallActionCornerRadius: CGFloat = 6
    static let shiftModeVerticalInset: CGFloat = 14
    static let choiceCornerRadius: CGFloat = 10
    static let timelineConnectorHeight: CGFloat = 2
    static let timelineDotSize: CGFloat = 10
    static let timelineHorizontalInset: CGFloat = 40
    static let timelineDotCount = 5
}
struct ScheduleStepperContent: View {
    @Bindable var viewModel: ScheduleEditViewModel
    let onDismiss: () -> Void
    var body: some View {
        VStack(spacing: ScheduleEditLayout.contentSpacing) {
            Text(AppStrings.localized("schedule.title.edit", defaultValue: "Edit Schedule"))
                .font(.system(size: 18, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
            ScheduleDateRangeCard(
                title: AppStrings.localized("schedule.current", defaultValue: "Current"),
                range: "\(viewModel.formattedCurrentStart) ~ \(viewModel.formattedCurrentEnd)",
                backgroundColor: Color.gray.opacity(0.08)
            )
            stepperRows
            if viewModel.hasStepperChanges {
                ScheduleDateRangeCard(
                    range: "\(viewModel.formattedShiftedStart) ~ \(viewModel.formattedShiftedEnd)",
                    subtitle: viewModel.deltaDescription,
                    backgroundColor: Color.blue.opacity(0.08)
                )
            }
            ScheduleEditErrorText(message: viewModel.errorMessage)
            Spacer()
            stepperActions
            ScheduleEditBottomButtons(
                onCancel: onDismiss,
                onConfirm: viewModel.confirmDateSelection,
                confirmDisabled: !viewModel.hasStepperChanges || !viewModel.mutationReadiness.isReady
            )
        }
        .padding(ScheduleEditLayout.contentSpacing)
    }
    private var stepperRows: some View {
        VStack(spacing: DSSpacing.gapMd) {
            ScheduleStepperRow(
                id: "day",
                label: AppStrings.localized("schedule.step.day", defaultValue: "1 day"),
                onMinus: { viewModel.adjustDays(-1) }, onPlus: { viewModel.adjustDays(1) }
            )
            ScheduleStepperRow(
                id: "week",
                label: AppStrings.localized("schedule.step.week", defaultValue: "1 week"),
                onMinus: { viewModel.adjustWeeks(-1) }, onPlus: { viewModel.adjustWeeks(1) }, emphasized: true
            )
            ScheduleStepperRow(
                id: "month",
                label: AppStrings.localized("schedule.step.month", defaultValue: "1 month"),
                onMinus: { viewModel.adjustMonths(-1) }, onPlus: { viewModel.adjustMonths(1) }
            )
        }
    }
    private var stepperActions: some View {
        HStack(spacing: DSSpacing.gapMd) {
            ScheduleSmallActionButton(
                title: AppStrings.localized("schedule.action.detail", defaultValue: "Choose date"),
                foregroundColor: .white, background: .fill(Color.black), action: viewModel.openDatePicker
            )
            if viewModel.hasStepperChanges {
                ScheduleSmallActionButton(
                    title: AppStrings.localized("app.action.reset", defaultValue: "Reset"),
                    foregroundColor: .gray, background: .stroke(Color.gray.opacity(0.3)), action: viewModel.resetShift
                )
            }
            Spacer()
        }
    }
}
struct ScheduleDatePickerContent: View {
    @Bindable var viewModel: ScheduleEditViewModel
    var body: some View {
        VStack(spacing: ScheduleEditLayout.contentSpacing) {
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
            ScheduleEditErrorText(message: viewModel.errorMessage)
            Spacer()
            ScheduleEditBottomButtons(
                onCancel: { viewModel.sheetStep = .stepperSelect },
                onConfirm: viewModel.confirmDateSelection,
                confirmDisabled: viewModel.selectedDate == nil || !viewModel.mutationReadiness.isReady
            )
        }
        .padding(ScheduleEditLayout.contentSpacing)
    }
}
struct ScheduleStepperRow: View {
    let id: String
    let label: String
    let onMinus: () -> Void
    let onPlus: () -> Void
    var emphasized = false
    var body: some View {
        HStack(spacing: DSSpacing.gapLg) {
            Text(label)
                .font(.system(size: 16, weight: emphasized ? .bold : .medium))
                .frame(width: ScheduleEditLayout.stepperLabelWidth, alignment: .leading)
            Spacer()
            ScheduleStepperButton(systemName: "chevron.left", action: onMinus)
                .accessibilityLabel(
                    accessibilityLabel(action: "schedule.accessibility.decrease", defaultValue: "Decrease %@")
                )
                .accessibilityIdentifier("schedule-edit-\(id)-minus")
            ScheduleStepperButton(systemName: "chevron.right", action: onPlus)
                .accessibilityLabel(
                    accessibilityLabel(action: "schedule.accessibility.increase", defaultValue: "Increase %@")
                )
                .accessibilityIdentifier("schedule-edit-\(id)-plus")
        }
        .padding(.horizontal, ScheduleEditLayout.smallHorizontalInset)
        .padding(.vertical, ScheduleEditLayout.compactVerticalInset)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.controlMd)
                .fill(emphasized ? Color.gray.opacity(0.06) : Color.clear)
        )
    }
    private func accessibilityLabel(action: String, defaultValue: String) -> String {
        String(format: AppStrings.localized(action, defaultValue: defaultValue), label)
    }
}
struct ScheduleEditErrorText: View {
    let message: String?
    var body: some View {
        if let message {
            Text(message)
                .font(.system(size: 13))
                .foregroundColor(.red)
                .multilineTextAlignment(.center)
                .padding(.horizontal, DSSpacing.screenMarginMd)
                .accessibilityIdentifier("schedule-edit-error")
        }
    }
}
struct ScheduleStepperButton: View {
    let systemName: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.primary)
                .frame(width: ScheduleEditLayout.stepperButtonSize, height: ScheduleEditLayout.stepperButtonSize)
                .background(
                    RoundedRectangle(cornerRadius: ScheduleEditLayout.choiceCornerRadius)
                        .fill(Color.gray.opacity(0.1))
                )
        }
    }
}
enum ScheduleSmallActionBackground {
    case fill(Color)
    case stroke(Color)
}
struct ScheduleSmallActionButton: View {
    let title: String
    let foregroundColor: Color
    let background: ScheduleSmallActionBackground
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(foregroundColor)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .padding(.vertical, ScheduleEditLayout.smallActionVerticalInset)
                .background(backgroundView)
        }
    }
    @ViewBuilder
    private var backgroundView: some View {
        switch background {
        case .fill(let color):
            RoundedRectangle(cornerRadius: ScheduleEditLayout.smallActionCornerRadius).fill(color)
        case .stroke(let color):
            RoundedRectangle(cornerRadius: ScheduleEditLayout.smallActionCornerRadius)
                .stroke(color, lineWidth: 1)
        }
    }
}
struct ScheduleDateRangeCard: View {
    let title: String?
    let range: String
    let subtitle: String?
    let backgroundColor: Color

    init(title: String, range: String, backgroundColor: Color) {
        self.title = title
        self.range = range
        self.subtitle = nil
        self.backgroundColor = backgroundColor
    }

    init(range: String, subtitle: String, backgroundColor: Color) {
        self.title = nil
        self.range = range
        self.subtitle = subtitle
        self.backgroundColor = backgroundColor
    }

    var body: some View {
        VStack(spacing: ScheduleEditLayout.compactSpacing) {
            if let title { Text(title).font(.system(size: 12, weight: .medium)).foregroundColor(.gray) }
            Text(range).font(.system(size: 16, weight: .semibold)).foregroundColor(.primary)
            if let subtitle { Text(subtitle).font(.system(size: 13)).foregroundColor(.secondary) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DSSpacing.componentPaddingYMd)
        .background(RoundedRectangle(cornerRadius: ScheduleEditLayout.choiceCornerRadius).fill(backgroundColor))
    }
}

struct ScheduleEditTimelineDiagram: View {
    var body: some View {
        HStack(spacing: ScheduleEditLayout.compactSpacing) {
            ForEach(0..<ScheduleEditLayout.timelineDotCount, id: \.self) { index in
                Circle().fill(index == 0 ? Color.black : Color.gray.opacity(0.3))
                    .frame(width: ScheduleEditLayout.timelineDotSize, height: ScheduleEditLayout.timelineDotSize)
                if index < ScheduleEditLayout.timelineDotCount - 1 {
                    Rectangle()
                        .fill(Color.gray.opacity(0.3))
                        .frame(height: ScheduleEditLayout.timelineConnectorHeight)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, ScheduleEditLayout.timelineHorizontalInset)
    }
}

struct ScheduleEditBottomButtons: View {
    let onCancel: () -> Void
    let onConfirm: () -> Void
    let confirmDisabled: Bool

    var body: some View {
        HStack(spacing: DSSpacing.gapMd) {
            button(
                title: AppStrings.localized("app.action.cancel", defaultValue: "Cancel"),
                foregroundColor: .primary,
                action: onCancel
            )
            button(
                title: AppStrings.localized("app.action.confirm", defaultValue: "Confirm"),
                foregroundColor: confirmDisabled ? .gray : .primary,
                disabled: confirmDisabled,
                action: onConfirm
            )
        }
    }

    private func button(
        title: String,
        foregroundColor: Color,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(foregroundColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DSSpacing.componentPaddingYLg)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlMd)
                        .stroke(disabled ? Color.gray.opacity(0.2) : Color.gray.opacity(0.3), lineWidth: 1)
                )
        }
        .disabled(disabled)
    }
}
