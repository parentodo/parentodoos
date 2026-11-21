import SwiftUI

// MARK: - Child Count Card

struct ChildCountCard: View {
    let illustration: FeltDollIllustration.Variant
    let imageAssetName: String
    let label: String
    let isSelected: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var usesStackedLayout: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        DSCard(.childCount(isSelected: isSelected)) {
            if usesStackedLayout {
                stackedCard
            } else {
                compactCard
            }
        }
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
                .padding(.trailing, DSSpacing.space24)
                .padding(.bottom, DSSpacing.space24)
        }
    }

    private var stackedCard: some View {
        VStack(spacing: DSSpacing.space8) {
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
        .padding(DSSpacing.space12)
    }

    private var cardLabel: some View {
        Text(label)
            .dsText(.titleSection, ink: .onPhoto)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
    }
}
