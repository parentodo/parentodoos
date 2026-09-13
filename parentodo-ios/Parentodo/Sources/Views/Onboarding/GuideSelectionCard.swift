import SwiftUI

// MARK: - Guide Selection Card

struct GuideSelectionCard: View {
    let guide: Guide
    let isSelected: Bool
    let targetText: String
    let onPreview: () -> Void
    let onToggle: () -> Void

    private var selectionActionTitle: String {
        if isSelected {
            return AppStrings.localized(
                "onboarding.guides.action.remove",
                defaultValue: "Remove this Guide"
            )
        }
        return AppStrings.localized(
            "onboarding.guides.action.select",
            defaultValue: "Select this Guide"
        )
    }

    private var itemCountText: String {
        AppStrings.format(
            "content.guide.item_count",
            defaultValue: "%d items",
            guide.items.count
        )
    }

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        cardLayout
            .padding(DSSpacing.componentPaddingXSm)
            .background(Color.onboardingSurfaceElevated)
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.surfaceMd)
                    .stroke(
                        isSelected
                            ? Color.onboardingSelectionBorder
                            : Color.onboardingBorder,
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.surfaceMd))
    }

    @ViewBuilder
    private var cardLayout: some View {
        if sizeCategory.isAccessibilityCategory {
            VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
                previewButton
                HStack {
                    Spacer(minLength: 0)
                    toggleButton
                }
            }
        } else {
            HStack(alignment: .center, spacing: DSSpacing.gapSm) {
                previewButton
                toggleButton
            }
        }
    }

    private var previewButton: some View {
        Button(action: onPreview) {
            HStack(alignment: .top, spacing: DSSpacing.gapLg) {
                Text(guide.icon)
                    .font(.system(size: 32))
                    .frame(
                        width: OnboardingLayout.guideIconSize,
                        height: OnboardingLayout.guideIconSize
                    )
                    .background(Color.onboardingSelectionBorder.opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.controlMd))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
                    Text(guide.displayTitle)
                        .font(.zenMaruMedium(18, relativeTo: .headline))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(guide.displaySubtitle)
                        .font(.zenMaruRegular(14, relativeTo: .body))
                        .foregroundStyle(Color.onboardingSecondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(targetText)
                        .font(.zenMaruMedium(13, relativeTo: .callout))
                        .foregroundStyle(Color.onboardingPrimaryActionBackground)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(itemCountText)
                        .font(.zenMaruRegular(13, relativeTo: .callout))
                        .foregroundStyle(Color.onboardingSecondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding-guide-\(guide.id)")
        .accessibilityLabel(guide.displayTitle)
        .accessibilityValue(targetText + ", " + itemCountText)
        .accessibilityHint(
            AppStrings.localized(
                "onboarding.guides.preview_hint",
                defaultValue: "Opens a preview of the Todos in this Guide."
            )
        )
    }

    private var toggleButton: some View {
        Button(action: onToggle) {
            VStack(spacing: DSSpacing.gapSm) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 28))
                    .foregroundStyle(
                        isSelected
                            ? Color.onboardingSelectionBorder
                            : Color.onboardingSecondaryText
                    )
                    .accessibilityHidden(true)

                if isSelected {
                    Text(
                        AppStrings.localized(
                            "onboarding.selection.selected",
                            defaultValue: "Selected"
                        )
                    )
                    .font(.zenMaruMedium(12, relativeTo: .caption))
                    .foregroundStyle(Color.onboardingSelectionBorder)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                }
            }
            .frame(minWidth: OnboardingLayout.touchTarget, minHeight: OnboardingLayout.touchTarget)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding-guide-toggle-\(guide.id)")
        .accessibilityLabel(selectionActionTitle)
        .accessibilityValue(
            isSelected
                ? AppStrings.localized(
                    "onboarding.selection.selected",
                    defaultValue: "Selected"
                )
                : AppStrings.localized(
                    "onboarding.selection.not_selected",
                    defaultValue: "Not selected"
                )
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

}
