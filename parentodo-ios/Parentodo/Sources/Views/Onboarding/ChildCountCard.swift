import SwiftUI

// MARK: - Child Count Card

struct ChildCountCard: View {
    let illustration: FeltDollIllustration.Variant
    let imageAssetName: String
    let label: String
    let isSelected: Bool
    @Environment(\.sizeCategory) private var sizeCategory

    private var usesStackedLayout: Bool {
        sizeCategory.isAccessibilityCategory
    }

    var body: some View {
        Group {
            if usesStackedLayout {
                stackedCard
            } else {
                compactCard
            }
        }
        .background(Color.onboardingSurfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: OnboardingLayout.cardCornerRadius)
                .stroke(
                    isSelected
                        ? Color.onboardingSelectionBorder
                        : Color.onboardingBorder,
                    lineWidth: isSelected ? 3 : 1
                )
        )
    }

    private var compactCard: some View {
        ZStack(alignment: .bottomTrailing) {
            IllustrationImageView(
                assetName: imageAssetName,
                fallbackVariant: illustration,
                height: OnboardingLayout.childCardImageHeight
            )
            .accessibilityHidden(true)

            cardLabel
                .padding(.trailing, DSSpacing.componentPaddingXLg)
                .padding(.bottom, DSSpacing.componentPaddingXLg)
        }
        .frame(minHeight: OnboardingLayout.childCardImageHeight)
    }

    private var stackedCard: some View {
        VStack(spacing: DSSpacing.gapSm) {
            IllustrationImageView(
                assetName: imageAssetName,
                fallbackVariant: illustration,
                height: OnboardingLayout.childCardImageHeight
            )
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity)

            cardLabel
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(DSSpacing.componentPaddingYMd)
    }

    private var cardLabel: some View {
        HStack(spacing: DSSpacing.gapSm) {
            Text(label)
                .font(.zenMaru(18, relativeTo: .headline))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DSSpacing.gapSm)

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 24))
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
                .font(.zenMaruMedium(13, relativeTo: .callout))
                .foregroundStyle(Color.onboardingSelectionBorder)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            }
        }
    }
}
