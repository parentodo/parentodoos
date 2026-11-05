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
            .padding(DSSpacing.cardInset)
            .background(Color.onboardingSurface)
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.cardLg)
                    .stroke(
                        isSelected
                            ? Color.onboardingSelectionBorder
                            : Color.onboardingBorder,
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.cardLg))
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
            HStack(alignment: .top, spacing: DSSpacing.gapMd) {
                Text(guide.icon)
                    .font(.system(size: 48))
                    .frame(width: 128, height: 128)
                    .background(Color.onboardingFillMuted)
                    .clipShape(RoundedRectangle(cornerRadius: 32))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: DSSpacing.gapSm) {
                    Text(guide.displayTitle)
                        .font(.zenMaru(18, relativeTo: .headline))
                        .foregroundStyle(Color.onboardingBodyText)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(guide.displaySubtitle)
                        .font(.zenMaru(14, relativeTo: .body))
                        .foregroundStyle(Color.onboardingBodyText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(targetText)
                        .font(.zenMaru(12, relativeTo: .callout))
                        .foregroundStyle(Color.onboardingSecondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(itemCountText)
                        .font(.zenMaru(12, relativeTo: .callout))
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
                    .parentodoFont(28)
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
