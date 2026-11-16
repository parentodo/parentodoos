import SwiftUI

extension ChildProfileView {
    var statusSelector: some View {
        segmentGroup {
            ForEach(BirthStatus.allCases) { option in
                statusButton(for: option)
            }
        }
    }

    var dateSelector: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            HStack(spacing: DSSpacing.space8) {
                if draft.birthDate == nil {
                    Button(action: prepareDatePicker) {
                        Label(
                            AppStrings.onboarding(
                                "onboarding.child_profile.date.choose",
                                defaultValue: "Choose a date"
                            ),
                            systemImage: "calendar"
                        )
                        .font(.zenMaru(DSFont.body, relativeTo: .body))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityIdentifier("onboarding-child-date-choose")
                } else {
                    DatePicker(
                        "",
                        selection: dateBinding,
                        displayedComponents: .date
                    )
                    .labelsHidden()
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                    .accessibilityLabel(dateFieldTitle)
                    .accessibilityIdentifier("onboarding-child-date")

                    Button(action: clearDate) {
                        Image(systemName: "xmark.circle.fill")
                            .symbolFont(20)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(DSColor.inkSecondary)
                    .accessibilityLabel(
                        AppStrings.onboarding("onboarding.child_profile.date.clear", defaultValue: "Clear date")
                    )
                    .accessibilityIdentifier("onboarding-child-date-clear")
                }
            }
            .frame(maxWidth: .infinity, minHeight: OnboardingLayout.controlMinHeight)
            .padding(.horizontal, DSSpacing.space12)
            .background(DSColor.surfacePage)
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.control)
                    .stroke(
                        dateError == nil
                            ? DSColor.strokeControl
                            : DSColor.inkAccent,
                        lineWidth: dateError == nil ? 1 : 2
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.control))

            if let dateError {
                OnboardingInlineError(message: dateError)
            }
        }
    }

    var genderSelector: some View {
        segmentGroup {
            ForEach(Child.Gender.allCases, id: \.rawValue) { gender in
                genderButton(for: gender)
            }
        }
    }

    func segmentGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        Group {
            if sizeCategory.isAccessibilityCategory {
                VStack(spacing: DSSpacing.space8) { content() }
            } else {
                HStack(spacing: 0) { content() }
                    .background(DSColor.surfacePage)
                    .overlay(
                        RoundedRectangle(cornerRadius: DSRadius.control)
                            .stroke(DSColor.strokeControl, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.control))
            }
        }
    }

    var datePickerSheet: some View {
        NavigationStack {
            VStack(spacing: DSSpacing.space16) {
                Text(dateFieldTitle)
                    .font(.zenMaru(DSFont.titleSection, relativeTo: .title3))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                DatePicker(
                    "",
                    selection: $datePickerValue,
                    displayedComponents: .date
                )
                .labelsHidden()
                .datePickerStyle(.graphical)
                .tint(DSColor.fillPrimary)
                .accessibilityLabel(dateFieldTitle)
                .accessibilityIdentifier("onboarding-child-date-sheet")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(DSSpacing.space24)
            .background(DSColor.surfacePage)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(
                        AppStrings.common("app.action.cancel", defaultValue: "Cancel")
                    ) {
                        isDatePickerPresented = false
                    }
                    .accessibilityIdentifier("onboarding-child-date-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(
                        AppStrings.common("app.action.done", defaultValue: "Done"),
                        action: confirmDate
                    )
                    .accessibilityIdentifier("onboarding-child-date-done")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    var dateFieldTitle: String {
        if draft.isBorn {
            return AppStrings.onboarding("onboarding.child_profile.date.birthday", defaultValue: "Birth date")
        }
        return AppStrings.onboarding("onboarding.child_profile.date.due", defaultValue: "Expected date")
    }

    private func statusButton(for option: BirthStatus) -> some View {
        let isSelected = draft.isBorn == option.isBorn
        return Button {
            updateDraft { $0.isBorn = option.isBorn }
        } label: {
            choiceLabel(title: option.title, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("onboarding-child-status-\(option.id)")
        .accessibilityLabel(option.title)
        .accessibilityValue(selectionValue(isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    func genderButton(for gender: Child.Gender) -> some View {
        let isSelected = draft.gender == gender
        return Button {
            updateDraft { $0.gender = gender }
        } label: {
            choiceLabel(title: gender.displayName, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier(
            "onboarding-child-gender-\(gender.rawValue.lowercased())"
        )
        .accessibilityLabel(gender.displayName)
        .accessibilityValue(selectionValue(isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    func choiceLabel(title: String, isSelected: Bool) -> some View {
        Text(title)
            .font(.zenMaru(DSFont.body, relativeTo: .body))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .frame(minHeight: DSControlHeight.field)
            .padding(.horizontal, DSSpacing.space8)
            .foregroundStyle(
                isSelected
                    ? DSColor.inkHeading
                    : DSColor.inkSecondary
            )
            .background(
                isSelected ? DSColor.fillMuted : DSColor.surfacePage
            )
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.control)
                    .stroke(DSColor.strokeControl, lineWidth: 1)
                    .opacity(sizeCategory.isAccessibilityCategory ? 1 : 0)
            )
    }

}

private enum BirthStatus: String, CaseIterable, Identifiable {
    case born
    case expecting

    var id: String { rawValue }

    var isBorn: Bool {
        self == .born
    }

    var title: String {
        switch self {
        case .born:
            return AppStrings.onboarding("onboarding.child_profile.status.born", defaultValue: "Born")
        case .expecting:
            return AppStrings.onboarding("onboarding.child_profile.status.expecting", defaultValue: "Expecting")
        }
    }
}
