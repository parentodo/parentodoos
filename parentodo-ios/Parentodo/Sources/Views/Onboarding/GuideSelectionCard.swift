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
            return AppStrings.onboarding("onboarding.guides.action.remove", defaultValue: "Remove this Guide")
        }
        return AppStrings.onboarding("onboarding.guides.action.select", defaultValue: "Select this Guide")
    }

    private var itemCountText: String {
        AppStrings.format(
            "Guides", "content.guide.item_count",
            defaultValue: "%d items",
            guide.items.count
        )
    }

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        cardLayout
            .padding(DSSpacing.space6)
            .background(DSColor.surfacePage)
            .overlay(
                RoundedRectangle(cornerRadius: DSRadius.cardLarge)
                    .stroke(
                        isSelected
                            ? DSColor.strokeSelection
                            : DSColor.strokeControl,
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: DSRadius.cardLarge))
    }

    @ViewBuilder
    private var cardLayout: some View {
        if sizeCategory.isAccessibilityCategory {
            VStack(alignment: .leading, spacing: DSSpacing.space8) {
                previewButton
                HStack {
                    Spacer(minLength: 0)
                    toggleButton
                }
            }
        } else {
            HStack(alignment: .center, spacing: DSSpacing.space8) {
                previewButton
                toggleButton
            }
        }
    }

    private var previewButton: some View {
        Button(action: onPreview) {
            HStack(alignment: .top, spacing: DSSpacing.space12) {
                GuideGlyphIcon(guideId: guide.id)
                    .frame(width: 128, height: 128)
                    .background(DSColor.fillMuted)
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.tile))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: DSSpacing.space8) {
                    Text(guide.displayTitle)
                        .font(.zenMaru(DSFont.titleCard, relativeTo: .headline))
                        .foregroundStyle(DSColor.inkBody)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(guide.displaySubtitle)
                        .font(.zenMaru(DSFont.bodySmall, relativeTo: .body))
                        .foregroundStyle(DSColor.inkBody)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(targetText)
                        .font(.zenMaru(DSFont.caption, relativeTo: .callout))
                        .foregroundStyle(DSColor.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(itemCountText)
                        .font(.zenMaru(DSFont.caption, relativeTo: .callout))
                        .foregroundStyle(DSColor.inkSecondary)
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
            AppStrings.onboarding(
                "onboarding.guides.preview_hint",
                defaultValue: "Opens a preview of the Todos in this Guide."
            )
        )
    }

    private var toggleButton: some View {
        Button(action: onToggle) {
            VStack(spacing: DSSpacing.space8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .symbolFont(28)
                    .foregroundStyle(
                        isSelected
                            ? DSColor.strokeSelection
                            : DSColor.inkSecondary
                    )
                    .accessibilityHidden(true)

                if isSelected {
                    Text(
                        AppStrings.onboarding("onboarding.selection.selected", defaultValue: "Selected")
                    )
                    .font(.zenMaru(DSFont.caption, relativeTo: .caption))
                    .foregroundStyle(DSColor.inkAccent)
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
                ? AppStrings.onboarding("onboarding.selection.selected", defaultValue: "Selected")
                : AppStrings.onboarding("onboarding.selection.not_selected", defaultValue: "Not selected")
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

}
