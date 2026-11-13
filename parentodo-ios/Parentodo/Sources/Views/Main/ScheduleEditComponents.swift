import SwiftUI

enum ScheduleEditLayout {
    static let contentSpacing: CGFloat = 20
    static let compactSpacing: CGFloat = 4
    static let smallHorizontalInset: CGFloat = 8
    static let compactVerticalInset: CGFloat = 4
    static let stepperButtonSize: CGFloat = 44
    static let minimumHitSize: CGFloat = 44
    static let smallActionCornerRadius: CGFloat = 6
    static let shiftModeVerticalInset: CGFloat = 12
    static let choiceCornerRadius: CGFloat = 10
}

struct ScheduleStepperContent: View {
    @Bindable var viewModel: ScheduleEditViewModel

    var body: some View {
        VStack(spacing: ScheduleEditLayout.contentSpacing) {
            ScheduleDateRangeCard(
                title: AppStrings.guides("schedule.current", defaultValue: "Current"),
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
            stepperActions
        }
    }

    private var stepperRows: some View {
        VStack(spacing: DSSpacing.gapMd) {
            ScheduleStepperRow(
                id: "day",
                label: AppStrings.guides("schedule.step.day", defaultValue: "1 day"),
                onMinus: { viewModel.adjustDays(-1) }, onPlus: { viewModel.adjustDays(1) }
            )
            ScheduleStepperRow(
                id: "week",
                label: AppStrings.guides("schedule.step.week", defaultValue: "1 week"),
                onMinus: { viewModel.adjustWeeks(-1) }, onPlus: { viewModel.adjustWeeks(1) }, emphasized: true
            )
            ScheduleStepperRow(
                id: "month",
                label: AppStrings.guides("schedule.step.month", defaultValue: "1 month"),
                onMinus: { viewModel.adjustMonths(-1) }, onPlus: { viewModel.adjustMonths(1) }
            )
        }
    }

    private var stepperActions: some View {
        HStack(spacing: DSSpacing.gapMd) {
            ScheduleSmallActionButton(
                title: AppStrings.guides("schedule.action.detail", defaultValue: "Choose date"),
                foregroundColor: .white,
                background: .fill(Color.black),
                identifier: "schedule-edit-open-date-picker",
                action: viewModel.openDatePicker
            )
            if viewModel.hasStepperChanges {
                ScheduleSmallActionButton(
                    title: AppStrings.common("app.action.reset", defaultValue: "Reset"),
                    foregroundColor: .gray,
                    background: .stroke(Color.gray.opacity(0.3)),
                    identifier: "schedule-edit-reset",
                    action: viewModel.resetShift
                )
            }
            Spacer()
        }
    }
}

struct ScheduleDatePickerContent: View {
    @Bindable var viewModel: ScheduleEditViewModel

    var body: some View {
        DatePicker(
            AppStrings.guides("schedule.date_picker.label", defaultValue: "Select date"),
            selection: Binding(
                get: { viewModel.selectedDate ?? Date.now },
                set: { viewModel.normalizeDatePickerSelection($0) }
            ),
            in: Date.now...,
            displayedComponents: [.date]
        )
        .datePickerStyle(.graphical)
        .labelsHidden()
        .accessibilityLabel(AppStrings.guides("schedule.date_picker.label", defaultValue: "Select date"))
        .accessibilityIdentifier("schedule-edit-date-picker")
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
                .parentodoFont(16, weight: emphasized ? .bold : .medium)
                .fixedSize(horizontal: true, vertical: false)
            Spacer()
            ScheduleStepperButton(systemName: "chevron.left", identifier: "schedule-edit-\(id)-minus", action: onMinus)
                .accessibilityLabel(
                    accessibilityLabel(action: "schedule.accessibility.decrease", defaultValue: "Decrease %@")
                )
            ScheduleStepperButton(systemName: "chevron.right", identifier: "schedule-edit-\(id)-plus", action: onPlus)
                .accessibilityLabel(
                    accessibilityLabel(action: "schedule.accessibility.increase", defaultValue: "Increase %@")
                )
        }
        .padding(.horizontal, ScheduleEditLayout.smallHorizontalInset)
        .padding(.vertical, ScheduleEditLayout.compactVerticalInset)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.controlMd)
                .fill(emphasized ? Color.gray.opacity(0.06) : Color.clear)
        )
    }

    private func accessibilityLabel(action: String, defaultValue: String) -> String {
        String(format: AppStrings.guides(action, defaultValue: defaultValue), label)
    }
}

struct ScheduleEditErrorText: View {
    let message: String?

    var body: some View {
        if let message {
            Text(message)
                .parentodoFont(13)
                .foregroundColor(.red)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("schedule-edit-error")
        }
    }
}

struct ScheduleStepperButton: View {
    let systemName: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .parentodoFont(16, weight: .semibold)
                .foregroundColor(.primary)
                .frame(width: ScheduleEditLayout.stepperButtonSize, height: ScheduleEditLayout.stepperButtonSize)
                .background(
                    RoundedRectangle(cornerRadius: ScheduleEditLayout.choiceCornerRadius)
                        .fill(Color.gray.opacity(0.1))
                )
        }
        .accessibilityIdentifier(identifier)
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
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .parentodoFont(15, weight: .medium)
                .foregroundColor(foregroundColor)
                .frame(minHeight: ScheduleEditLayout.minimumHitSize)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .background(backgroundView)
        }
        .accessibilityIdentifier(identifier)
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

    init(title: String?, range: String, subtitle: String?, backgroundColor: Color) {
        self.title = title
        self.range = range
        self.subtitle = subtitle
        self.backgroundColor = backgroundColor
    }

    init(title: String, range: String, backgroundColor: Color) {
        self.init(title: title, range: range, subtitle: nil, backgroundColor: backgroundColor)
    }

    init(range: String, subtitle: String, backgroundColor: Color) {
        self.init(title: nil, range: range, subtitle: subtitle, backgroundColor: backgroundColor)
    }

    var body: some View {
        VStack(spacing: ScheduleEditLayout.compactSpacing) {
            if let title { Text(title).parentodoFont(12, weight: .medium).foregroundColor(.gray) }
            Text(range).parentodoFont(16, weight: .semibold).foregroundColor(.primary)
            if let subtitle { Text(subtitle).parentodoFont(13).foregroundColor(.secondary) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DSSpacing.componentPaddingYMd)
        .background(RoundedRectangle(cornerRadius: ScheduleEditLayout.choiceCornerRadius).fill(backgroundColor))
    }
}

struct ScheduleEditConfirmButton: View {
    let title: String
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .parentodoFont(18, weight: .medium)
                .foregroundColor(isDisabled ? .gray : .primary)
                .frame(maxWidth: .infinity)
                .frame(minHeight: ScheduleEditLayout.minimumHitSize)
                .padding(.vertical, DSSpacing.componentPaddingYLg)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlMd)
                        .stroke(isDisabled ? Color.gray.opacity(0.2) : Color.gray.opacity(0.3), lineWidth: 1)
                )
        }
        .disabled(isDisabled)
        .accessibilityIdentifier("schedule-edit-confirm")
    }
}
