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
        .background(DSColor.surfacePage)
        .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: OnboardingLayout.cardCornerRadius)
                .stroke(
                    isSelected ? DSColor.strokeSelection : .clear,
                    lineWidth: 2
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
        Text(label)
            .font(.zenMaru(DSFont.titleSection, relativeTo: .title3))
            .foregroundStyle(DSColor.inkOnPhoto)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
    }
}
