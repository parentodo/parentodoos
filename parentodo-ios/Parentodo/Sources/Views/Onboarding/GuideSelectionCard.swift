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

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        DSCard(.content) { cardLayout }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: DSRadius.cardLarge)
                        .stroke(DSColor.strokeSelection, lineWidth: DSLineWidth.emphasis)
                }
            }
    }

    @ViewBuilder
    private var cardLayout: some View {
        if dynamicTypeSize.isAccessibilitySize {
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
                GuidePhotoTile(guideId: guide.id)

                VStack(alignment: .leading, spacing: DSSpacing.space8) {
                    Text(guide.displayTitle)
                        .dsText(.titleCard)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(guide.displaySubtitle)
                        .dsText(.bodySmall)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(targetText)
                        .dsText(.caption, ink: .secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(itemCountText)
                        .dsText(.caption, ink: .secondary)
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
                DSCheckGlyph(isOn: isSelected, isEnabled: true)
                    .accessibilityHidden(true)

                if isSelected {
                    Text(
                        AppStrings.onboarding("onboarding.selection.selected", defaultValue: "Selected")
                    )
                    .dsText(.caption, ink: .accent)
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
