import SwiftUI

struct ScheduleStepperContent: View {
    @Bindable var viewModel: ScheduleEditViewModel

    var body: some View {
        VStack(spacing: DSSpacing.sectionGap) {
            ScheduleDateRangeCard(
                title: AppStrings.guides("schedule.current", defaultValue: "Current"),
                range: currentRange,
                backgroundColor: Color.onboardingFillMuted
            )
            stepperRows
            if viewModel.hasStepperChanges {
                ScheduleDateRangeCard(
                    range: shiftedRange,
                    subtitle: viewModel.deltaDescription,
                    backgroundColor: Color.onboardingTagSurface
                )
            }
            stepperActions
        }
    }

    private var currentRange: String {
        "\(viewModel.formattedCurrentStart) ~ \(viewModel.formattedCurrentEnd)"
    }

    private var shiftedRange: String {
        "\(viewModel.formattedShiftedStart) ~ \(viewModel.formattedShiftedEnd)"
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
                variant: .filled,
                identifier: "schedule-edit-open-date-picker",
                action: viewModel.openDatePicker
            )
            if viewModel.hasStepperChanges {
                ScheduleSmallActionButton(
                    title: AppStrings.common("app.action.reset", defaultValue: "Reset"),
                    variant: .outlined,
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
        HStack(spacing: DSSpacing.gapSm) {
            Text(label)
                .font(DSFont.bodyMd.swiftUIFont)
                .foregroundColor(DSColor.contentPrimaryDefaultColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            ScheduleStepperButton(
                systemName: "chevron.left",
                identifier: "schedule-edit-\(id)-minus",
                action: onMinus
            )
            .accessibilityLabel(
                accessibilityLabel(action: "schedule.accessibility.decrease", defaultValue: "Decrease %@")
            )
            ScheduleStepperButton(
                systemName: "chevron.right",
                identifier: "schedule-edit-\(id)-plus",
                action: onPlus
            )
            .accessibilityLabel(
                accessibilityLabel(action: "schedule.accessibility.increase", defaultValue: "Increase %@")
            )
        }
        .padding(.horizontal, DSSpacing.gapSm)
        .padding(.vertical, DSSpacing.gapXs)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.controlMd)
                .fill(emphasized ? Color.onboardingFillMuted : Color.clear)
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
                .font(DSFont.bodySm.swiftUIFont)
                .foregroundColor(Color.onboardingError)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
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
                .font(DSFont.labelMd.swiftUIFont)
                .foregroundColor(DSColor.contentPrimaryDefaultColor)
                .frame(width: OnboardingLayout.touchTarget, height: OnboardingLayout.touchTarget)
                .background(
                    RoundedRectangle(cornerRadius: DSRadius.controlSm)
                        .fill(Color.onboardingFillMuted)
                )
                .contentShape(RoundedRectangle(cornerRadius: DSRadius.controlSm))
        }
        .accessibilityIdentifier(identifier)
    }
}

enum ScheduleSmallActionVariant {
    case filled
    case outlined
}

struct ScheduleSmallActionButton: View {
    let title: String
    let variant: ScheduleSmallActionVariant
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(DSFont.labelSm.swiftUIFont)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundColor(
                    variant == .filled
                        ? Color.onboardingPrimaryActionForeground
                        : Color.onboardingSecondaryText
                )
                .frame(minHeight: OnboardingLayout.touchTarget)
                .padding(.horizontal, DSSpacing.componentPaddingXSm)
                .background(backgroundView)
                .contentShape(Capsule())
        }
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private var backgroundView: some View {
        switch variant {
        case .filled:
            Capsule().fill(Color.onboardingPrimaryActionBackground)
        case .outlined:
            Capsule().strokeBorder(Color.onboardingControlBorder, lineWidth: 1)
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
        VStack(spacing: DSSpacing.gapXs) {
            if let title {
                Text(title)
                    .font(DSFont.captionDefault.swiftUIFont)
                    .foregroundColor(DSColor.contentSecondaryDefaultColor)
            }
            Text(range)
                .font(DSFont.bodyMd.swiftUIFont)
                .foregroundColor(DSColor.contentPrimaryDefaultColor)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(subtitle)
                    .font(DSFont.bodySm.swiftUIFont)
                    .foregroundColor(DSColor.contentSecondaryDefaultColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DSSpacing.componentPaddingXSm)
        .padding(.vertical, DSSpacing.componentPaddingYMd)
        .background(RoundedRectangle(cornerRadius: DSRadius.controlMd).fill(backgroundColor))
    }
}
