import SwiftUI

struct ScheduleStepperContent: View {
    @Bindable var viewModel: ScheduleEditViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space20) {
            ScheduleDateRangeCard(
                caption: AppStrings.guides("schedule.current", defaultValue: "Current"),
                range: "\(viewModel.formattedCurrentStart) ~ \(viewModel.formattedCurrentEnd)",
                tone: .current
            )
            VStack(spacing: 0) {
                stepperRow(.day, label: AppStrings.guides("schedule.step.day", defaultValue: "1 day"))
                stepperRow(.week, label: AppStrings.guides("schedule.step.week", defaultValue: "1 week"))
                stepperRow(.month, label: AppStrings.guides("schedule.step.month", defaultValue: "1 month"))
                ScheduleChooseDateRow(action: viewModel.openDatePicker)
            }
            proposal
        }
    }

    private func stepperRow(_ unit: ScheduleEditViewModel.StepUnit, label: String) -> some View {
        ScheduleStepperRow(
            id: unit.accessibilityID,
            label: label,
            canMoveEarlier: viewModel.canStep(unit, by: -1),
            canMoveLater: viewModel.canStep(unit, by: 1),
            onEarlier: { viewModel.step(unit, by: -1) },
            onLater: { viewModel.step(unit, by: 1) }
        )
    }

    /// The slot is laid out before the first change so the arrows never move under a finger
    /// and the fitted sheet does not grow when the proposal appears.
    private var proposal: some View {
        let hasChanges = viewModel.hasStepperChanges
        return ScheduleDateRangeCard(
            caption: hasChanges ? viewModel.deltaDescription : " ",
            range: "\(viewModel.formattedShiftedStart) ~ \(viewModel.formattedShiftedEnd)",
            tone: .proposed
        ) {
            DSButton(
                AppStrings.common("app.action.reset", defaultValue: "Reset"),
                variant: .pinkText,
                size: .small,
                accessibilityIdentifier: "schedule-edit-reset",
                action: viewModel.resetShift
            )
        }
        .opacity(hasChanges ? 1 : 0)
        .accessibilityHidden(!hasChanges)
        .disabled(!hasChanges)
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
        .tint(DSColor.fillPrimary)
        .labelsHidden()
        .accessibilityLabel(AppStrings.guides("schedule.date_picker.label", defaultValue: "Select date"))
        .accessibilityIdentifier("schedule-edit-date-picker")
    }
}

/// A §6.6 settings row whose trailing slot is two 44pt grey icon capsules. Leading moves the
/// schedule earlier and trailing moves it later, as on a timeline.
struct ScheduleStepperRow: View {
    let id: String
    let label: String
    var canMoveEarlier = true
    var canMoveLater = true
    let onEarlier: () -> Void
    let onLater: () -> Void

    var body: some View {
        DSListRow(label, style: .setting) {
            HStack(spacing: DSSpacing.space12) {
                arrow(later: false, action: onEarlier).disabled(!canMoveEarlier)
                arrow(later: true, action: onLater).disabled(!canMoveLater)
            }
            .padding(.vertical, DSSpacing.space8)
        }
    }

    private func arrow(later: Bool, action: @escaping () -> Void) -> some View {
        DSButton(
            icon: Image(systemName: later ? "chevron.right" : "chevron.left"),
            accessibilityLabel: Self.arrowAccessibilityLabel(amount: label, later: later),
            variant: .grey,
            size: .medium,
            accessibilityIdentifier: "schedule-edit-\(id)-\(later ? "plus" : "minus")",
            action: action
        )
    }

    /// One format per direction, so each language places the amount itself ("1주 이전", "1週前").
    static func arrowAccessibilityLabel(amount: String, later: Bool) -> String {
        let format = later
            ? AppStrings.guides("schedule.accessibility.later", defaultValue: "%@ later")
            : AppStrings.guides("schedule.accessibility.earlier", defaultValue: "%@ earlier")
        return String(format: format, amount)
    }
}

/// A §6.6 status row (title and a 7x14 chevron) that opens the calendar step.
struct ScheduleChooseDateRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DSListRow(AppStrings.guides("schedule.action.detail", defaultValue: "Choose date"), style: .status) {
                DSChevronGlyph(direction: .trailing)
                    .padding(.trailing, DSSpacing.space16)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("schedule-edit-open-date-picker")
    }
}

struct ScheduleEditErrorText: View {
    let message: String?

    var body: some View {
        if let message {
            Text(message)
                .dsText(.bodySmall, ink: .accent)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("schedule-edit-error")
        }
    }
}

/// The current window on `fill.muted` and the proposed one on `fill.tag`, each a caption over
/// the date range, with an optional trailing action.
struct ScheduleDateRangeCard<Accessory: View>: View {
    enum Tone {
        case current, proposed
    }

    let caption: String
    let range: String
    let tone: Tone
    let accessory: Accessory

    init(caption: String, range: String, tone: Tone, @ViewBuilder accessory: () -> Accessory) {
        self.caption = caption
        self.range = range
        self.tone = tone
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: DSSpacing.space8) {
            VStack(alignment: .leading, spacing: DSSpacing.space4) {
                Text(caption)
                    .dsText(.bodySmall, ink: tone == .current ? .secondary : .heading)
                Text(range)
                    .dsText(.body, ink: .heading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            accessory
        }
        .padding(.horizontal, DSSpacing.space20)
        .padding(.vertical, DSSpacing.space12)
        .background(
            RoundedRectangle(cornerRadius: DSRadius.surfaceMd)
                .fill(tone == .current ? DSColor.fillMuted : DSColor.fillTag)
        )
    }
}

extension ScheduleDateRangeCard where Accessory == EmptyView {
    init(caption: String, range: String, tone: Tone) {
        self.init(caption: caption, range: range, tone: tone) { EmptyView() }
    }
}

private extension ScheduleEditViewModel.StepUnit {
    var accessibilityID: String {
        switch self {
        case .day: "day"
        case .week: "week"
        case .month: "month"
        }
    }
}
