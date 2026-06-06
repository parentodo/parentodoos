import SwiftUI

struct NewEditView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    @State private var viewModel: NewEditViewModel

    init(store: FamilyDataStore) {
        _viewModel = State(
            initialValue: NewEditViewModel(store: store)
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 24) {
                        titleSection
                        guideSection
                        dateTimeSection
                        subjectSection
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }
                .background(Color.parentodoBg)

                DualBottomButtons(
                    backTitle: AppStrings.localized("app.action.cancel", defaultValue: "Cancel"),
                    nextTitle: AppStrings.localized("app.action.save", defaultValue: "Save"),
                    nextDisabled: !viewModel.canSave || viewModel.isSaving,
                    onBack: { dismiss() },
                    onNext: handleSave
                )
            }
            .navigationTitle(AppStrings.localized("new_edit.title", defaultValue: "New Todo"))
            .navigationBarTitleDisplayMode(.inline)
            .alert(AppStrings.localized("app.alert.error", defaultValue: "Error"), isPresented: .init(
                get: { viewModel.saveError != nil },
                set: { if !$0 { viewModel.saveError = nil } }
            )) {
                Button(AppStrings.localized("app.action.ok", defaultValue: "OK")) { viewModel.saveError = nil }
            } message: {
                Text(viewModel.saveError ?? "")
            }
        }
    }

    private func handleSave() {
        Task {
            let result = await viewModel.validateAndSave()
            switch result {
            case .success:
                dismiss()
            case .emptyTitle:
                titleFocused = true
            case .saveFailed:
                break
            }
        }
    }

    // MARK: - Title Section

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: AppStrings.localized("new_edit.section.title", defaultValue: "Title"))

            TextField(AppStrings.localized("new_edit.placeholder.title", defaultValue: "Enter"), text: $viewModel.title)
                .font(.system(size: 16))
                .foregroundColor(.primary)
                .focused($titleFocused)
                .onChange(of: viewModel.title) {
                    if viewModel.showTitleError {
                        viewModel.showTitleError = false
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            viewModel.showTitleError
                                ? Color.red
                                : Color.gray.opacity(0.3),
                            lineWidth: viewModel.showTitleError
                                ? 2 : 1
                        )
                )
                .padding(.horizontal, 24)
        }
    }

    // MARK: - Guide Section

    private var guideSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: AppStrings.localized("new_edit.section.guide", defaultValue: "Guide"))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    SelectableChip(
                        label: AppStrings.localized("new_edit.guide.none", defaultValue: "None"),
                        isSelected: viewModel.selectedGuide == nil
                    ) {
                        animateChipSelection {
                            viewModel.selectGuide(nil)
                        }
                    }

                    ForEach(viewModel.guideDisplayItems) { item in
                        SelectableChip(
                            label: item.title,
                            isSelected: viewModel.selectedGuide?.id
                                == item.record.id
                        ) {
                            animateChipSelection {
                                viewModel.selectGuide(item.record)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }

    // MARK: - DateTime Section

    private var dateTimeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            dateTimeHeader
            fixedAndMonthChips
            portionRow
            calendarPicker
        }
    }

    private var dateTimeHeader: some View {
        HStack {
            NewEditSectionLabel(title: AppStrings.localized("new_edit.section.date_time", defaultValue: "Date & Time"))
            Spacer()
            Text(viewModel.todayDateString)
                .font(.system(size: 13))
                .foregroundColor(.secondary)
                .padding(.trailing, 24)
        }
    }

    private var fixedAndMonthChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(
                    [DateChipCategory.today, .tomorrow,
                     .thisWeek, .nextWeek],
                    id: \.id
                ) { chip in
                    SelectableChip(
                        label: chip.displayName,
                        isSelected: viewModel.selectedChip == chip
                    ) {
                        animateChipSelection {
                            viewModel.selectChip(chip)
                        }
                    }
                }

                ForEach(viewModel.monthChips, id: \.id) { chip in
                    SelectableChip(
                        label: chip.displayName,
                        isSelected: viewModel.selectedChip == chip
                    ) {
                        animateChipSelection {
                            viewModel.selectChip(chip)
                        }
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
                    ForEach(MonthPortionSelection.allCases) { p in
                        PortionChip(
                            portion: p,
                            isSelected: viewModel.selectedPortion == p
                        ) {
                            animateChipSelection {
                                viewModel.selectPortion(p)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
            .transition(
                .opacity.combined(with: .move(edge: .top))
            )
        }
    }

    @ViewBuilder
    private var calendarPicker: some View {
        if viewModel.showCalendarPicker {
            DatePicker(
                AppStrings.localized("new_edit.date_picker.title", defaultValue: "Select Date"),
                selection: Binding(
                    get: { viewModel.selectedDate ?? Date.now },
                    set: { viewModel.selectSpecificDate($0) }
                ),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .padding(.horizontal, 24)
            .transition(
                .opacity.combined(with: .move(edge: .top))
            )
        }
    }

    // MARK: - Subject Section

    private var subjectSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            NewEditSectionLabel(title: AppStrings.localized("new_edit.section.subject", defaultValue: "Subject"))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(viewModel.subjectPickerOptions) { option in
                        switch option.category {
                        case .family, .undetermined:
                            SubjectChip(
                                label: option.label,
                                isSelected: viewModel.isSubjectOptionSelected(option)
                            ) {
                                viewModel.selectSubjectOption(option)
                            }
                        case .member, .extended:
                            if let member = option.member {
                                ChildAvatarCard(
                                    member: member,
                                    isSelected: viewModel.isSubjectOptionSelected(option)
                                ) {
                                    viewModel.selectSubjectOption(option)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
            }

            extendedMemberEntry
        }
    }

    private var extendedMemberEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(
                    AppStrings.localized(
                        "new_edit.extended_member.placeholder",
                        defaultValue: "Extended member label"
                    ),
                    text: $viewModel.extendedMemberLabel
                )
                    .font(.system(size: 14))
                    .textInputAutocapitalization(.words)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.gray.opacity(0.3), lineWidth: 1)
                    )

                Button(AppStrings.localized("app.action.add", defaultValue: "Add")) {
                    Task { await viewModel.createAndSelectExtendedMember() }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 64, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(
                            viewModel.canCreateExtendedMember
                                ? Color.parentodoPinkDark
                                : Color.gray.opacity(0.4)
                        )
                )
                .disabled(!viewModel.canCreateExtendedMember)
            }
            .padding(.horizontal, 24)

            if let error = viewModel.extendedMemberError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundColor(.red)
                    .padding(.horizontal, 24)
            }
        }
    }

    private func animateChipSelection(_ action: () -> Void) {
        withAnimation(.spring(duration: 0.3)) {
            action()
        }
    }
}

// MARK: - Section Label

private struct NewEditSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.secondary)
            .padding(.horizontal, 24)
    }
}

// MARK: - Child Avatar Card

private struct ChildAvatarCard: View {
    let member: FamilyMemberInfo
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                avatarCircle
                nameLabel
                selectionBadge
            }
        }
    }

    private var avatarCircle: some View {
        ZStack {
            Circle()
                .fill(
                    isSelected
                        ? Color.parentodoPink
                        : Color(red: 0.96, green: 0.94, blue: 0.92)
                )
                .frame(width: 72, height: 72)

            FeltDollAvatar(style: member.avatarStyle, size: 52)

            if isSelected {
                Circle()
                    .stroke(
                        Color.parentodoPinkDark, lineWidth: 2.5
                    )
                    .frame(width: 72, height: 72)
            }
        }
    }

    private var nameLabel: some View {
        Text(member.name)
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(.primary)
    }

    private var selectionBadge: some View {
        Text(isSelected ? "Remove" : "Select")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(
                isSelected ? .white : .parentodoPinkDark
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(
                    isSelected
                        ? Color.parentodoPinkDark
                        : Color.parentodoPink.opacity(0.4)
                )
            )
    }
}

private struct SubjectChip: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(isSelected ? .white : .parentodoPinkDark)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(
                    Capsule().fill(
                        isSelected
                            ? Color.parentodoPinkDark
                            : Color.parentodoPink.opacity(0.4)
                    )
                )
        }
    }
}
