import SwiftUI
import UIKit

// MARK: - Color Extension

extension Color {
    // Figma design tokens (extracted via Figma MCP)
    static let parentodoPink = Color.onboardingPrimaryActionBackground
    static let parentodoPinkDark = Color.onboardingSelectionBorder
    static let parentodoBg = Color.onboardingSurface
    static let parentodoWarmBg = Color(red: 0.95, green: 0.93, blue: 0.91)
    static let parentodoCardBg = Color.onboardingSurfaceElevated
    static let parentodoText = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.84, green: 0.79, blue: 0.83, alpha: 1)
        }
        return UIColor(red: 0.380, green: 0.380, blue: 0.380, alpha: 1)
    })
    static let parentodoTextSecondary = Color.onboardingSecondaryText
    static let parentodoTextWarm = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.80, green: 0.74, blue: 0.72, alpha: 1)
        }
        return UIColor(red: 0.490, green: 0.431, blue: 0.416, alpha: 1)
    })
    static let parentodoLighterGrey = Color.onboardingBorder
    static let parentodoPinkButton = Color.onboardingPrimaryActionBackground

    // Hex initializer
    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

// MARK: - Design Tokens

enum Radius {
    static let capsuleButton: CGFloat = 30
}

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
                    .foregroundStyle(Color.onboardingPrimaryActionForeground)
                    .background(Color.onboardingPrimaryActionBackground)
                    .clipShape(RoundedRectangle(cornerRadius: OnboardingLayout.buttonCornerRadius))
            }
            .accessibilityIdentifier(identifier)
            .frame(maxWidth: OnboardingLayout.contentMaxWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, OnboardingLayout.screenMargin)
            .padding(.top, DSSpacing.componentPaddingXLg)
            .padding(.bottom, DSSpacing.componentPaddingXLg)
        }
        .background(Color.onboardingSurface)
    }
}

// MARK: - Dual Bottom Buttons (Back + Next)

struct DualBottomButtons: View {
    var backTitle: String = "Back"
    var nextTitle: String = "Next"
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
                            ? Color.onboardingPrimaryActionDisabledForeground
                            : Color.onboardingPrimaryActionForeground
                    )
                    .background(
                        backDisabled
                            ? Color.onboardingPrimaryActionDisabledBackground
                            : Color.onboardingPrimaryActionBackground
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
                            ? Color.onboardingPrimaryActionDisabledForeground
                            : Color.onboardingPrimaryActionForeground
                    )
                    .background(
                        nextDisabled
                            ? Color.onboardingPrimaryActionDisabledBackground
                            : Color.onboardingPrimaryActionBackground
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
        .background(Color.onboardingSurface)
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
                .foregroundColor(.parentodoPinkDark)
                .frame(width: size, height: size)
                .background(Color.parentodoPink.opacity(0.3))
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
            .foregroundStyle(Color.onboardingBodyText)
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
