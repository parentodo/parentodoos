import SwiftUI
import UIKit

// MARK: - Figma Font Helpers

extension Font {
    static func zenMaru(
        _ size: CGFloat,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> Font {
        .custom("ZenMaruGothic-Bold", size: size, relativeTo: textStyle)
    }

    static func zenMaruRegular(
        _ size: CGFloat,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> Font {
        .custom("ZenMaruGothic-Regular", size: size, relativeTo: textStyle)
    }

    static func zenMaruMedium(
        _ size: CGFloat,
        relativeTo textStyle: Font.TextStyle = .body
    ) -> Font {
        .custom("ZenMaruGothic-Medium", size: size, relativeTo: textStyle)
    }
}

// MARK: - Bottom Action Button (Single)

struct BottomActionButton: View {
    let title: String
    var identifier: String = "bottom-action-button"
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: action) {
                Text(title)
                    .font(.zenMaru(16, relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: OnboardingLayout.controlMinHeight)
                    .padding(.horizontal, DSSpacing.componentPaddingXLg)
                    .foregroundStyle(DSColor.inkOnPrimary)
                    .background(DSColor.fillPrimary)
                    .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.buttonCornerRadius))
            }
            .accessibilityIdentifier(identifier)
            .frame(maxWidth: OnboardingLayout.contentMaxWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, OnboardingLayout.screenMargin)
            .padding(.top, DSSpacing.componentPaddingXLg)
            .padding(.bottom, DSSpacing.componentPaddingXLg)
        }
        .background(DSColor.surfacePage)
    }
}

// MARK: - Dual Bottom Buttons (Back + Next)

struct DualBottomButtons: View {
    var backTitle: String
    var nextTitle: String
    var backIdentifier: String = "dual-back"
    var nextIdentifier: String = "dual-next"
    var backDisabled: Bool = false
    var nextDisabled: Bool = false
    var onBack: () -> Void
    var onNext: () -> Void

    var body: some View {
        HStack(spacing: DSSpacing.sectionGap) {
            Button(action: onBack) {
                Text(backTitle)
                    .font(.zenMaru(16, relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: OnboardingLayout.controlMinHeight)
                    .padding(.horizontal, DSSpacing.componentPaddingXSm)
                    .foregroundStyle(
                        backDisabled
                            ? DSColor.inkSecondary
                            : DSColor.inkOnPrimary
                    )
                    .background(
                        backDisabled
                            ? DSColor.fillPrimaryDisabled
                            : DSColor.fillPrimary
                    )
                    .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.buttonCornerRadius))
            }
            .disabled(backDisabled)
            .accessibilityIdentifier(backIdentifier)

            Button(action: onNext) {
                Text(nextTitle)
                    .font(.zenMaru(16, relativeTo: .headline))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: OnboardingLayout.controlMinHeight)
                    .padding(.horizontal, DSSpacing.componentPaddingXSm)
                    .foregroundStyle(
                        nextDisabled
                            ? DSColor.inkSecondary
                            : DSColor.inkOnPrimary
                    )
                    .background(
                        nextDisabled
                            ? DSColor.fillPrimaryDisabled
                            : DSColor.fillPrimary
                    )
                    .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.buttonCornerRadius))
            }
            .disabled(nextDisabled)
            .accessibilityIdentifier(nextIdentifier)
        }
        .frame(maxWidth: OnboardingLayout.contentMaxWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, OnboardingLayout.screenMargin)
        .padding(.top, DSSpacing.componentPaddingXLg)
        .padding(.bottom, DSSpacing.componentPaddingXLg)
        .background(DSColor.surfacePage)
    }
}

// MARK: - Section Header

struct SectionHeader: View {
    let title: String

    var body: some View {
        HStack {
            Text(title)
                .parentodoFont(14, weight: .semibold)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

// MARK: - Equatable for AppFlow

extension AppState.AppFlow: Equatable {}

// MARK: - Avatar Image View (Photo with fallback)

struct AvatarImageView: View {
    let style: FamilyMember.FamilyAvatarStyle
    var size: CGFloat = 36

    var body: some View {
        if let photo = style.imageAsset.image {
            photo
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            FeltDollAvatar(style: style, size: size)
        }
    }
}

// MARK: - Guide Image View (Photo with SF Symbol fallback)

struct GuideImageView: View {
    let guide: SampleGuide
    var size: CGFloat = 56

    var body: some View {
        if let assetName = guide.imageAssetName,
           let photo = ImageAsset(rawValue: assetName)?.image {
            photo
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            Image(systemName: guide.icon)
                .parentodoFont(size * 0.5)
                .foregroundColor(DSColor.fillPrimary)
                .frame(width: size, height: size)
                .background(DSColor.fillPrimary.opacity(0.3))
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}

// MARK: - Illustration Image View (Photo with programmatic fallback)

struct IllustrationImageView: View {
    let assetName: String
    let fallbackVariant: FeltDollIllustration.Variant
    var height: CGFloat = 140

    var body: some View {
        if let photo = ImageAsset(rawValue: assetName)?.image {
            photo
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 16))
        } else {
            FeltDollIllustration(variant: fallbackVariant, height: height)
        }
    }
}

struct GuideGlyphIcon: View {
    let guideId: String
    var size: CGFloat = 48

    var body: some View {
        Image(systemName: Self.symbol(for: guideId))
            .font(.system(size: size))
            .foregroundStyle(DSColor.inkBody)
            .accessibilityHidden(true)
    }

    static func symbol(for guideId: String) -> String {
        let id = guideId.lowercased()
        let rules: [(String, String)] = [
            ("baby_first", "heart.fill"),
            ("prenatal", "stethoscope"),
            ("birth_prepar", "bag.fill"),
            ("postpartum", "heart.fill"),
            ("diet", "figure.walk"),
            ("admin", "doc.text.fill"),
            ("government", "doc.text.fill"),
            ("vaccination", "syringe"),
            ("baby_food", "fork.knife"),
            ("baby_item", "cup.and.saucer.fill"),
            ("milestone", "gift.fill"),
            ("memorial", "gift.fill"),
            ("childcare", "house.fill"),
            ("summer", "sun.max.fill"),
            ("growth", "figure.child"),
            ("elementary", "backpack.fill"),
            ("school", "backpack.fill"),
            ("kindergarten", "backpack.fill"),
            ("grade", "backpack.fill")
        ]
        for (keyword, symbol) in rules where id.contains(keyword) {
            return symbol
        }
        return "sparkles"
    }
}
