import SwiftUI

struct GuideAssignmentView: View {
    let guide: Guide
    let availableChildren: [FamilyMemberInfo]
    let isSchoolGuide: Bool
    let entryYearDisplay: String?
    let entryYearAdjustmentDisplay: String
    let resolvedItems: [ResolvedGuideEntry]
    let isSaving: Bool
    @Binding var selectedChild: FamilyMemberInfo?
    @Binding var showDatePicker: Bool
    @Binding var pickedDate: Date
    @Binding var entryYearAdjust: Int
    let onClose: () -> Void
    let onSave: () -> Void

    private var isSaveEnabled: Bool {
        selectedChild != nil && !isSaving && anchorIsReady && hasUnendedItem
    }

    /// SR-029: a Guide whose items have all ended adds nothing, so there is nothing to save.
    private var hasUnendedItem: Bool {
        resolvedItems.contains { !$0.isPast }
    }

    private var anchorIsReady: Bool {
        guard let child = selectedChild else { return false }
        return child.birthDate != nil || !showDatePicker
    }

    private var saveBlockedHint: String? {
        guard selectedChild != nil, !anchorIsReady else { return nil }
        return AppStrings.common(
            "contents.assignment.birth_date_required",
            defaultValue: "Confirm the birth date to continue."
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.space12) {
                    GuideHeroImage(guideId: guide.id, onBack: onClose)
                    GuideTitleBlock(guide: guide)
                        .padding(.horizontal, DSSpacing.space24)
                        .padding(.bottom, DSSpacing.space12)
                    GuideChildSelectionView(
                        availableChildren: availableChildren,
                        selectedChild: $selectedChild,
                        showDatePicker: $showDatePicker,
                        pickedDate: $pickedDate,
                        entryYearAdjust: $entryYearAdjust
                    )
                    if isSchoolGuide, selectedChild != nil, let entryYearDisplay {
                        GuideSchoolEntryYearAdjustment(
                            entryYearDisplay: entryYearDisplay,
                            adjustmentDisplay: entryYearAdjustmentDisplay,
                            entryYearAdjust: $entryYearAdjust
                        )
                    }
                    GuideItemPreviewSection(
                        selectedChild: selectedChild,
                        resolvedItems: resolvedItems
                    )
                }
                .padding(.bottom, DSSpacing.space24)
            }

            if let saveBlockedHint {
                Text(saveBlockedHint)
                    .dsText(.bodySmall, ink: .secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, DSSpacing.space24)
                    .accessibilityIdentifier("contents-guide-assignment-hint")
            }

            DSActionBar([
                DSRoleAction(.secondary, DSAction(
                    AppStrings.common("app.action.close", defaultValue: "Close"),
                    accessibilityIdentifier: "contents-guide-assignment-close"
                ) { onClose() }),
                DSRoleAction(.primary, DSAction(
                    AppStrings.common("app.action.save", defaultValue: "Save"),
                    accessibilityIdentifier: "contents-guide-assignment-save"
                ) { onSave() }, availability: isSaveEnabled ? .enabled : .disabled())
            ])
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

private struct GuideSchoolEntryYearAdjustment: View {
    let entryYearDisplay: String
    let adjustmentDisplay: String
    @Binding var entryYearAdjust: Int

    var body: some View {
        VStack(spacing: DSSpacing.space8) {
            Text(
                AppStrings.guides("content.assignment.entry_year.title", defaultValue: "Expected school entry year")
            )
            .dsText(.body)

            HStack(spacing: DSSpacing.space16) {
                Button {
                    entryYearAdjust -= 1
                } label: {
                    Text("-1")
                        .dsText(.body)
                        .frame(width: DSHitArea.minimum, height: DSControlHeight.iconCell)
                        .background(Capsule().fill(DSColor.fillMuted))
                }
                .accessibilityLabel(
                    AppStrings.guides(
                        "content.assignment.entry_year.decrease",
                        defaultValue: "Decrease entry year by 1 year"
                    )
                )
                .accessibilityIdentifier("contents-entry-year-minus")

                Text(entryYearDisplay)
                    .monospacedDigit()
                    .dsText(.titleCard)

                Button {
                    entryYearAdjust += 1
                } label: {
                    Text("+1")
                        .dsText(.body)
                        .frame(width: DSHitArea.minimum, height: DSControlHeight.iconCell)
                        .background(Capsule().fill(DSColor.fillMuted))
                }
                .accessibilityLabel(
                    AppStrings.guides(
                        "content.assignment.entry_year.increase",
                        defaultValue: "Increase entry year by 1 year"
                    )
                )
                .accessibilityIdentifier("contents-entry-year-plus")
            }

            if entryYearAdjust != 0 {
                Text(adjustmentDisplay)
                    .dsText(.caption, ink: .secondary)
            }
        }
        .padding(.horizontal, DSSpacing.space24)
    }
}
