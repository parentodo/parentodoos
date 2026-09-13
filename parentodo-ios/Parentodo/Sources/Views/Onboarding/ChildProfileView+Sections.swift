import SwiftUI

extension ChildProfileView {
    var statusSelector: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
            profileFieldLabel(
                AppStrings.localized(
                    "onboarding.child_profile.status.label",
                    defaultValue: "Status"
                )
            )

            if sizeCategory.isAccessibilityCategory {
                VStack(spacing: DSSpacing.gapSm) {
                    ForEach(BirthStatus.allCases) { option in
                        statusButton(for: option)
                    }
                }
            } else {
                HStack(spacing: DSSpacing.gapSm) {
                    ForEach(BirthStatus.allCases) { option in
                        statusButton(for: option)
                    }
                }
            }
        }
    }

    var dateSelector: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
            profileFieldLabel(dateFieldTitle)

            HStack(spacing: DSSpacing.gapSm) {
                if draft.birthDate == nil {
                    Button(action: prepareDatePicker) {
                        Label(
                            AppStrings.localized(
                                "onboarding.child_profile.date.choose",
                                defaultValue: "Choose a date"
                            ),
                            systemImage: "calendar"
                        )
                        .font(.zenMaruMedium(15, relativeTo: .body))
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
                    .font(.zenMaruMedium(15, relativeTo: .body))
                    .accessibilityLabel(dateFieldTitle)
                    .accessibilityIdentifier("onboarding-child-date")

                    Button(action: clearDate) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                    }
                    .foregroundStyle(Color.onboardingSecondaryText)
                    .accessibilityLabel(
                        AppStrings.localized(
                            "onboarding.child_profile.date.clear",
                            defaultValue: "Clear date"
                        )
                    )
                    .accessibilityIdentifier("onboarding-child-date-clear")
                }
            }
            .frame(maxWidth: .infinity, minHeight: OnboardingLayout.controlMinHeight)
            .padding(.horizontal, DSSpacing.componentPaddingXSm)
            .background(Color.onboardingSurfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.controlLg)
                    .stroke(
                        dateError == nil
                            ? Color.onboardingBorder
                            : Color.onboardingError,
                        lineWidth: dateError == nil ? 1 : 2
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.controlLg))

            if let dateError {
                OnboardingInlineError(message: dateError)
            }
        }
    }

    var genderSelector: some View {
        VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
            profileFieldLabel(
                AppStrings.localized(
                    "onboarding.child_profile.gender.label",
                    defaultValue: "Gender"
                )
            )

            if sizeCategory.isAccessibilityCategory {
                VStack(spacing: DSSpacing.gapSm) {
                    ForEach(Child.Gender.allCases, id: \.rawValue) { gender in
                        genderButton(for: gender)
                    }
                }
            } else {
                HStack(spacing: DSSpacing.gapSm) {
                    ForEach(Child.Gender.allCases, id: \.rawValue) { gender in
                        genderButton(for: gender)
                    }
                }
            }
        }
    }

    var datePickerSheet: some View {
        NavigationStack {
            VStack(spacing: DSSpacing.gapLg) {
                Text(dateFieldTitle)
                    .font(.zenMaru(20, relativeTo: .title3))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                DatePicker(
                    "",
                    selection: $datePickerValue,
                    displayedComponents: .date
                )
                .labelsHidden()
                .datePickerStyle(.graphical)
                .tint(Color.onboardingPrimaryActionBackground)
                .accessibilityLabel(dateFieldTitle)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(OnboardingLayout.screenMargin)
            .background(Color.onboardingSurface)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(
                        AppStrings.localized(
                            "app.action.cancel",
                            defaultValue: "Cancel"
                        )
                    ) {
                        isDatePickerPresented = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(
                        AppStrings.localized(
                            "app.action.done",
                            defaultValue: "Done"
                        ),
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
            return AppStrings.localized(
                "onboarding.child_profile.date.birthday",
                defaultValue: "Birth date"
            )
        }
        return AppStrings.localized(
            "onboarding.child_profile.date.due",
            defaultValue: "Expected date"
        )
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
        HStack(spacing: DSSpacing.gapSm) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18))
                .accessibilityHidden(true)
            Text(title)
                .font(.zenMaruMedium(15, relativeTo: .body))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: OnboardingLayout.controlMinHeight)
        .padding(.horizontal, DSSpacing.gapSm)
        .foregroundStyle(
            isSelected
                ? Color.onboardingSelectionBorder
                : Color.onboardingSecondaryText
        )
        .background(Color.onboardingSurfaceElevated)
        .overlay(
            RoundedRectangle(cornerRadius: DSRadius.controlLg)
                .stroke(
                    isSelected
                        ? Color.onboardingSelectionBorder
                        : Color.onboardingBorder,
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: DSRadius.controlLg))
    }

    func profileFieldLabel(_ title: String) -> some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.zenMaruMedium(15, relativeTo: .body))
                .foregroundStyle(.primary)
            Text("*")
                .font(.zenMaruMedium(15, relativeTo: .body))
                .foregroundStyle(Color.onboardingError)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(title), " + AppStrings.localized(
                "onboarding.field.required",
                defaultValue: "required"
            )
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
            return AppStrings.localized(
                "onboarding.child_profile.status.born",
                defaultValue: "Born"
            )
        case .expecting:
            return AppStrings.localized(
                "onboarding.child_profile.status.expecting",
                defaultValue: "Expecting"
            )
        }
    }
}
