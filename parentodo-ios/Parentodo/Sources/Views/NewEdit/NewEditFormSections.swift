import SwiftUI

struct NewEditGuideSection: View {
    @Bindable var viewModel: NewEditViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(
                title: AppStrings.localized(
                    "new_edit.section.guide",
                    defaultValue: "Guide"
                )
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    SelectableChip(
                        label: AppStrings.localized(
                            "new_edit.guide.none",
                            defaultValue: "None"
                        ),
                        isSelected: viewModel.selectedGuide == nil
                    ) {
                        selectGuide(nil)
                    }

                    ForEach(viewModel.guideDisplayItems) { item in
                        SelectableChip(
                            label: item.title,
                            isSelected: viewModel.selectedGuide?.id == item.record.id
                        ) {
                            selectGuide(item.record)
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }

    private func selectGuide(_ guide: GuideRecord?) {
        withAnimation(.spring(duration: 0.3)) {
            viewModel.selectGuide(guide)
        }
    }
}

struct NewEditDateTimeSection: View {
    @Bindable var viewModel: NewEditViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            dateTimeHeader
            dateChips
            portionRow
            calendarPicker
        }
    }

    private var dateTimeHeader: some View {
        HStack {
            NewEditSectionLabel(
                title: AppStrings.localized(
                    "new_edit.section.date_time",
                    defaultValue: "Date & Time"
                )
            )
            Spacer()
            Text(viewModel.todayDateString)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .padding(.trailing, 24)
        }
    }

    private var dateChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(
                    [DateChipCategory.today, .tomorrow, .thisWeek, .nextWeek],
                    id: \.id
                ) { chip in
                    SelectableChip(
                        label: chip.displayName,
                        isSelected: viewModel.selectedChip == chip
                    ) {
                        selectChip(chip)
                    }
                }

                ForEach(viewModel.monthChips, id: \.id) { chip in
                    SelectableChip(
                        label: chip.displayName,
                        isSelected: viewModel.selectedChip == chip
                    ) {
                        selectChip(chip)
                    }
                }
            }
            .padding(.horizontal, 24)
        }
    }

    @ViewBuilder
    private var portionRow: some View {
        if viewModel.showPortionRow {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MonthPortionSelection.allCases) { portion in
                        PortionChip(
                            portion: portion,
                            isSelected: viewModel.selectedPortion == portion
                        ) {
                            selectPortion(portion)
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    @ViewBuilder
    private var calendarPicker: some View {
        if viewModel.showCalendarPicker {
            DatePicker(
                AppStrings.localized(
                    "new_edit.date_picker.title",
                    defaultValue: "Select Date"
                ),
                selection: Binding(
                    get: { viewModel.selectedDate ?? Date.now },
                    set: { viewModel.selectSpecificDate($0) }
                ),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .padding(.horizontal, 24)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func selectChip(_ chip: DateChipCategory) {
        withAnimation(.spring(duration: 0.3)) {
            viewModel.selectChip(chip)
        }
    }

    private func selectPortion(_ portion: MonthPortionSelection) {
        withAnimation(.spring(duration: 0.3)) {
            viewModel.selectPortion(portion)
        }
    }
}

struct NewEditSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 24)
    }
}
