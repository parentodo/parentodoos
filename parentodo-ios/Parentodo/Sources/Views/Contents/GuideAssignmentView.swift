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
        selectedChild != nil && !isSaving && anchorIsReady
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
                VStack(alignment: .leading, spacing: DSSpacing.space20) {
                    GuideHeroImage(guideId: guide.id, onBack: onClose)
                    GuideAssignmentHeader(guide: guide)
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
                .padding(.bottom, 80)
            }

            if let saveBlockedHint {
                Text(saveBlockedHint)
                    .font(.zenMaru(DSFont.bodySmall, relativeTo: .subheadline))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, DSSpacing.space20)
                    .accessibilityIdentifier("contents-guide-assignment-hint")
            }

            GuideAssignmentActions(
                isSaveEnabled: isSaveEnabled,
                onClose: onClose,
                onSave: onSave
            )
        }
    }
}

private struct GuideAssignmentHeader: View {
    let guide: Guide

    var body: some View {
        VStack(spacing: DSSpacing.space8) {
            Text(guide.displayTitle)
                .font(.zenMaru(DSFont.titleDetail, relativeTo: .title2))
                .foregroundStyle(DSColor.inkBody)
                .multilineTextAlignment(.center)
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)

            Text(guide.displaySubtitle)
                .font(.zenMaru(DSFont.body, relativeTo: .body))
                .foregroundStyle(DSColor.inkBody)
                .multilineTextAlignment(.center)
                .frame(maxWidth: OnboardingLayout.contentMaxWidth)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DSSpacing.space20)
        .padding(.top, DSSpacing.space20)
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
            .font(.zenMaru(DSFont.body, relativeTo: .body))

            HStack(spacing: DSSpacing.space16) {
                Button {
                    entryYearAdjust -= 1
                } label: {
                    Text("-1")
                        .font(.zenMaru(DSFont.body, relativeTo: .body))
                        .frame(width: 44, height: 36)
                        .background(Color.gray.opacity(0.12))
                        .cornerRadius(DSRadius.tagLarge)
                }
                .accessibilityLabel(
                    AppStrings.guides(
                        "content.assignment.entry_year.decrease",
                        defaultValue: "Decrease entry year by 1 year"
                    )
                )
                .accessibilityIdentifier("contents-entry-year-minus")

                Text(entryYearDisplay)
                    .font(.zenMaru(DSFont.titleCard, relativeTo: .title3))
                    .monospacedDigit()

                Button {
                    entryYearAdjust += 1
                } label: {
                    Text("+1")
                        .font(.zenMaru(DSFont.body, relativeTo: .body))
                        .frame(width: 44, height: 36)
                        .background(Color.gray.opacity(0.12))
                        .cornerRadius(DSRadius.tagLarge)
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
                    .font(.zenMaru(DSFont.caption, relativeTo: .caption))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, DSSpacing.space20)
    }
}

private struct GuideAssignmentActions: View {
    let isSaveEnabled: Bool
    let onClose: () -> Void
    let onSave: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.space12) {
            Button(action: onClose) {
                Text(AppStrings.common("app.action.close", defaultValue: "Close"))
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.gray.opacity(0.12))
                    .foregroundColor(.primary)
                    .cornerRadius(DSRadius.thumbL)
            }
            .accessibilityIdentifier("contents-guide-assignment-close")

            Button(action: onSave) {
                Text(AppStrings.common("app.action.save", defaultValue: "Save"))
                    .font(.zenMaru(DSFont.body, relativeTo: .body))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(isSaveEnabled ? DSColor.fillPrimary : DSColor.fillPrimaryDisabled)
                    .foregroundColor(isSaveEnabled ? DSColor.inkOnPrimary : DSColor.inkSecondary)
                    .cornerRadius(DSRadius.thumbL)
            }
            .disabled(!isSaveEnabled)
            .accessibilityIdentifier("contents-guide-assignment-save")
        }
        .padding(.horizontal, DSSpacing.space20)
        .padding(.vertical, DSSpacing.space12)
        .background(DSColor.surfacePage)
    }
}
