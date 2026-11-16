import SwiftUI

extension ChildProfileView {
    var statusSelector: some View {
        choiceGroup(
            selection: Binding(
                get: { draft.isBorn },
                set: { value in updateDraft { $0.isBorn = value } }
            ),
            segments: BirthStatus.allCases.map {
                DSSegment($0.isBorn, title: $0.title, accessibilityIdentifier: "onboarding-child-status-\($0.id)")
            }
        )
    }

    var dateSelector: some View {
        VStack(alignment: .leading, spacing: DSSpacing.space8) {
            ZStack(alignment: .trailing) {
                dateRow
                if draft.birthDate != nil {
                    clearDateButton
                }
            }

            if let dateError {
                OnboardingInlineError(message: dateError)
            }
        }
    }

    var genderSelector: some View {
        choiceGroup(
            selection: Binding(
                get: { draft.gender },
                set: { value in updateDraft { $0.gender = value } }
            ),
            segments: Child.Gender.allCases.map {
                DSSegment(
                    $0,
                    title: $0.displayName,
                    accessibilityIdentifier: "onboarding-child-gender-\($0.rawValue.lowercased())"
                )
            }
        )
    }

    @ViewBuilder
    func choiceGroup<Value: Hashable>(selection: Binding<Value>, segments: [DSSegment<Value>]) -> some View {
        if sizeCategory.isAccessibilityCategory {
            VStack(spacing: DSSpacing.space8) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    stackedChoice(segment, selection: selection)
                }
            }
        } else {
            DSSegmentedControl(selection: selection, segments: segments)
        }
    }

    private func stackedChoice<Value: Hashable>(
        _ segment: DSSegment<Value>,
        selection: Binding<Value>
    ) -> some View {
        let isSelected = segment.value == selection.wrappedValue
        return Button {
            selection.wrappedValue = segment.value
        } label: {
            Text(segment.title)
                .dsText(.body, ink: isSelected ? .onPrimary : .secondary)
                .frame(maxWidth: .infinity, minHeight: DSControlHeight.field)
                .dsSurface(.segmentCell(index: 0, count: 1, isSelected: isSelected))
                .contentShape(Rectangle())
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(segment.accessibilityIdentifier)
    }

    private var dateRow: some View {
        let birthDate = draft.birthDate
        return Button(action: prepareDatePicker) {
            DSFieldChrome(lines: .single, state: dateError == nil ? .idle : .invalid) {
                if let birthDate {
                    Text(GuideChildSelectionState.birthDateText(birthDate, deviceCalendar: calendar))
                        .dsText(.body, ink: .input)
                } else {
                    Text(
                        AppStrings.onboarding(
                            "onboarding.child_profile.date.choose",
                            defaultValue: "Choose a date"
                        )
                    )
                    .dsText(.body, ink: .secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DSFlatButtonStyle())
        .accessibilityLabel(
            birthDate == nil
                ? AppStrings.onboarding("onboarding.child_profile.date.choose", defaultValue: "Choose a date")
                : dateFieldTitle
        )
        .accessibilityValue(
            birthDate.map { GuideChildSelectionState.birthDateText($0, deviceCalendar: calendar) } ?? ""
        )
        .accessibilityIdentifier(birthDate == nil ? "onboarding-child-date-choose" : "onboarding-child-date")
    }

    private var clearDateButton: some View {
        Button(action: clearDate) {
            Image(systemName: "xmark.circle.fill")
                .symbolFont(20)
                .accessibilityHidden(true)
                .foregroundStyle(DSColor.inkSecondary)
                .frame(width: OnboardingLayout.touchTarget, height: OnboardingLayout.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSFlatButtonStyle())
        .padding(.trailing, DSSpacing.space4)
        .accessibilityLabel(
            AppStrings.onboarding("onboarding.child_profile.date.clear", defaultValue: "Clear date")
        )
        .accessibilityIdentifier("onboarding-child-date-clear")
    }

    var datePickerSheet: some View {
        NavigationStack {
            VStack(spacing: DSSpacing.space16) {
                Text(dateFieldTitle)
                    .dsText(.titleSection)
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
                    Button {
                        isDatePickerPresented = false
                    } label: {
                        Text(AppStrings.common("app.action.cancel", defaultValue: "Cancel"))
                            .dsText(.body, ink: .secondary)
                    }
                    .accessibilityIdentifier("onboarding-child-date-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: confirmDate) {
                        Text(AppStrings.common("app.action.done", defaultValue: "Done"))
                            .dsText(.body, ink: .accent)
                    }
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
