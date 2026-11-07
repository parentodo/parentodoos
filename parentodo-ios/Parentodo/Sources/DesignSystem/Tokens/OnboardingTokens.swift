import SwiftUI
import UIKit

// MARK: - Figma semantic colours

/// Colours from the Figma "Screen Design" file (canvas 1:3873). Light values are
/// the frame values; dark and high-contrast variants are derived. Text tokens
/// must reach WCAG AA 4.5:1 against their surface, so where a Figma text value
/// is lighter the nearest darker step of the same hue is used. See
/// docs/figma-sync/design-decisions.md.
extension Color {
    static let onboardingPrimaryActionBackground = adaptive(
        light: 0xFFAAAA, dark: 0xFF8F8F, highLight: 0xFF9C9C, highDark: 0xFFA0A0
    )

    /// Figma uses white here (1.81:1 on #FFAAAA); body ink measures 8.56:1.
    static let onboardingPrimaryActionForeground = adaptive(
        light: 0x242424, dark: 0x1F1F1F, highLight: 0x000000, highDark: 0x000000
    )

    static let onboardingPrimaryActionDisabledBackground = adaptive(
        light: 0xF7F7F7, dark: 0x2A2725, highLight: 0xE9E9E9, highDark: 0x3A3431
    )

    /// Figma #9E9E9E is 2.67:1, so grey 900 is used.
    static let onboardingPrimaryActionDisabledForeground = adaptive(
        light: 0x666666, dark: 0x8A8078, highLight: 0x404040, highDark: 0xB0A69E
    )

    /// Figma #9E9E9E is 2.67:1 on white, so grey 900 is used.
    static let onboardingSecondaryText = adaptive(
        light: 0x666666, dark: 0x9A928E, highLight: 0x404040, highDark: 0xC4BAB4
    )

    static let onboardingSelectionBorder = adaptive(
        light: 0xFF8484, dark: 0xFF8F8F, highLight: 0xC5031A, highDark: 0xFFC8C8
    )

    /// Figma #FF7171 is 2.67:1, so red 600 is used on the light surface.
    static let onboardingError = adaptive(
        light: 0xC5031A, dark: 0xFF9A9A, highLight: 0x92020C, highDark: 0xFFB4B4
    )

    static let onboardingSurface = adaptive(
        light: 0xFFFFFF, dark: 0x121212, highLight: 0xFFFFFF, highDark: 0x000000
    )

    static let onboardingSurfaceElevated = adaptive(
        light: 0xFFFFFF, dark: 0x1E1A18, highLight: 0xFFFFFF, highDark: 0x241F1C
    )

    static let onboardingBorder = adaptive(
        light: 0xE3E3E3, dark: 0x3A3431, highLight: 0x9E9E9E, highDark: 0x8A8078
    )

    /// Outlined controls need a 3:1 boundary on the cream sheet. `onboardingBorder`
    /// measures 1.09:1 there, so the muted ink (4.9:1) carries the outline instead.
    static let onboardingControlBorder = onboardingMutedInk

    /// Figma #7D6E6A measures 4.87:1 on white.
    static let onboardingBodyText = adaptive(
        light: 0x7D6E6A, dark: 0xC9BEB8, highLight: 0x503F36, highDark: 0xE8DCD5
    )

    /// Wordmark ink over the start_hero artwork. White measures 1.47:1 on the
    /// artwork's beige field, brown 700 measures 6.9:1. See D-23.
    static let onboardingHeroInk = adaptive(
        light: 0x503F36, dark: 0xE8DCD5, highLight: 0x221109, highDark: 0xFFFFFF
    )

    /// Figma #616161 measures 6.2:1 on white.
    static let onboardingHeadingText = adaptive(
        light: 0x616161, dark: 0xD6D0CC, highLight: 0x242424, highDark: 0xFFFFFF
    )

    static let onboardingFillMuted = adaptive(
        light: 0xF7F7F7, dark: 0x2A2725, highLight: 0xE9E9E9, highDark: 0x3A3431
    )

    static let onboardingCream = adaptive(
        light: 0xF8F6EC, dark: 0x241F1C, highLight: 0xF8F6EC, highDark: 0x2E2724
    )

    static let onboardingTagSurface = adaptive(
        light: 0xFFF0EE, dark: 0x2E2320, highLight: 0xFFE6E3, highDark: 0x3A2A26
    )

    static let onboardingWarmAccent = adaptive(
        light: 0x897651, dark: 0xC2AE85, highLight: 0x503F36, highDark: 0xE8DCD5
    )

    static let onboardingComplete = adaptive(
        light: 0x80DC61, dark: 0x5FB845, highLight: 0x4FA832, highDark: 0x7FD960
    )

    /// Figma #C4C4C4 is 1.9:1, so grey 900 is used.
    static let onboardingMutedInk = adaptive(
        light: 0x666666, dark: 0x9A928E, highLight: 0x404040, highDark: 0xC4BAB4
    )

    /// Fixed ink for labels drawn on a light photo. The photo does not follow
    /// the appearance, so this value must not either.
    static let onboardingPhotoInk = Color(red: 125.0 / 255.0, green: 110.0 / 255.0, blue: 106.0 / 255.0)

    static func adaptive(light: UInt, dark: UInt, highLight: UInt, highDark: UInt) -> Color {
        Color(uiColor: UIColor { traits in
            if traits.accessibilityContrast == .high {
                return UIColor(hex: traits.userInterfaceStyle == .dark ? highDark : highLight)
            }
            return UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1
        )
    }
}

// MARK: - Figma layout tokens

enum OnboardingLayout {
    static let screenMargin = DSSpacing.screenMarginFrame
    static let contentMaxWidth: CGFloat = 327
    static let headerTopPadding: CGFloat = 8
    static let headerBottomPadding: CGFloat = 12
    static let sectionSpacing = DSSpacing.gapXl
    static let compactSpacing = DSSpacing.gapSm
    static let controlMinHeight = DSControlHeight.field
    static let touchTarget: CGFloat = 44
    static let cardCornerRadius = DSRadius.surfaceXl
    static let buttonCornerRadius = DSRadius.capsule
    static let avatarSize: CGFloat = 227
    static let profileAvatarContainerSize: CGFloat = 227
    static let childCardImageHeight: CGFloat = 169
    static let guideIconSize: CGFloat = 72
    static let codeSlotSpacing: CGFloat = 8
    static let pageTitleTopInset: CGFloat = 60
    static let rowGap: CGFloat = 12
}
