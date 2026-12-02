import SwiftUI

struct NewEditGuideSection: View {
    @Bindable var viewModel: NewEditViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            NewEditSectionLabel(
                title: AppStrings.todos("new_edit.section.guide", defaultValue: "Guide")
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSSpacing.space8) {
                    SelectableChip(
                        label: AppStrings.todos("new_edit.guide.none", defaultValue: "None"),
                        isSelected: viewModel.selectedGuide == nil
                    ) {
                        selectGuide(nil)
                    }

                    ForEach(viewModel.guideDisplayItems) { item in
                        SelectableChip(
                            label: item.title,
                            isSelected: viewModel.selectedGuide?.id == item.id
                        ) {
                            selectGuide(item.id)
                        }
                    }
                }
                .padding(.horizontal, DSSpacing.space24)
            }
        }
    }

    private func selectGuide(_ guideRecordID: String?) {
        withAnimation(.spring(duration: 0.3)) {
            viewModel.selectGuide(guideRecordID)
        }
    }
}

struct NewEditDateTimeSection: View {
    @Bindable var viewModel: NewEditViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            dateTimeHeader
            dateChips
            portionRow
            calendarPicker
        }
    }

    private var dateTimeHeader: some View {
        HStack {
            NewEditSectionLabel(
                title: AppStrings.todos("new_edit.section.date_time", defaultValue: "Date & Time")
            )
            Spacer()
            Text(viewModel.dateHeaderText)
                .dsText(.bodySmall, ink: .secondary)
                .padding(.trailing, DSSpacing.space24)
        }
    }

    private var dateChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DSSpacing.space8) {
                ForEach(
                    [DateChipCategory.today, .tomorrow, .thisWeek, .nextWeek],
                    id: \.id
                ) { chip in
                    SelectableChip(
                        label: chip.displayName(in: viewModel.calendar),
                        isSelected: viewModel.selectedChip == chip,
                        identifier: "edit-chip-\(chip.id)"
                    ) {
                        selectChip(chip)
                    }
                }

                ForEach(viewModel.monthChips, id: \.id) { chip in
                    SelectableChip(
                        label: chip.displayName(in: viewModel.calendar),
                        isSelected: viewModel.selectedChip == chip
                    ) {
                        selectChip(chip)
                    }
                }
            }
            .padding(.horizontal, DSSpacing.space24)
        }
    }

    @ViewBuilder
    private var portionRow: some View {
        if viewModel.showPortionRow {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DSSpacing.space8) {
                    ForEach(MonthPortionSelection.allCases) { portion in
                        PortionChip(
                            portion: portion,
                            isSelected: viewModel.selectedPortion == portion
                        ) {
                            selectPortion(portion)
                        }
                        .disabled(!viewModel.isPortionSelectable(portion))
                    }
                }
                .padding(.horizontal, DSSpacing.space24)
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var calendarPicker: some View {
        if viewModel.showCalendarPicker, let scope = viewModel.datePickerRange {
            DatePicker(
                AppStrings.todos("new_edit.date_picker.title", defaultValue: "Select Date"),
                selection: Binding(
                    get: { viewModel.datePickerSelection },
                    set: { viewModel.selectSpecificDate($0) }
                ),
                in: scope,
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .tint(DSColor.fillPrimary)
            .environment(\.calendar, viewModel.calendar)
            .padding(.horizontal, DSSpacing.space24)
            .transition(.opacity)
            .accessibilityIdentifier("edit-date-picker")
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
