import SwiftUI
import UIKit

// MARK: - Onboarding semantic colors

/// Semantic colors used by the onboarding flow.
///
/// These values deliberately do not reuse the legacy pastel pink. The primary
/// action pair keeps a WCAG AA-safe contrast in both appearance modes and in
/// Increased Contrast mode.
extension Color {
    static let onboardingPrimaryActionBackground = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.42, green: 0.12, blue: 0.34, alpha: 1)
        }
        if traits.accessibilityContrast == .high {
            return UIColor(red: 0.27, green: 0.06, blue: 0.21, alpha: 1)
        }
        return UIColor(red: 0.48, green: 0.12, blue: 0.36, alpha: 1)
    })

    static let onboardingPrimaryActionForeground = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark,
           traits.accessibilityContrast != .high {
            return UIColor.white
        }
        return UIColor.white
    })

    static let onboardingPrimaryActionDisabledBackground = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.27, green: 0.20, blue: 0.25, alpha: 1)
        }
        return UIColor(red: 0.79, green: 0.75, blue: 0.78, alpha: 1)
    })

    static let onboardingPrimaryActionDisabledForeground = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.74, green: 0.68, blue: 0.73, alpha: 1)
        }
        // Keep disabled CTA text above the AA contrast floor against the
        // light disabled surface instead of relying on opacity alone.
        return UIColor(red: 0.29, green: 0.25, blue: 0.29, alpha: 1)
    })

    static let onboardingSecondaryText = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.84, green: 0.79, blue: 0.83, alpha: 1)
        }
        if traits.accessibilityContrast == .high {
            return UIColor(red: 0.22, green: 0.19, blue: 0.21, alpha: 1)
        }
        return UIColor(red: 0.35, green: 0.32, blue: 0.34, alpha: 1)
    })

    static let onboardingSelectionBorder = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.93, green: 0.62, blue: 0.83, alpha: 1)
        }
        if traits.accessibilityContrast == .high {
            return UIColor(red: 0.27, green: 0.06, blue: 0.21, alpha: 1)
        }
        return UIColor(red: 0.48, green: 0.12, blue: 0.36, alpha: 1)
    })

    static let onboardingError = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 1.00, green: 0.58, blue: 0.55, alpha: 1)
        }
        return UIColor(red: 0.67, green: 0.10, blue: 0.08, alpha: 1)
    })

    static let onboardingSurface = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.08, green: 0.05, blue: 0.08, alpha: 1)
        }
        return UIColor.white
    })

    static let onboardingSurfaceElevated = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.15, green: 0.10, blue: 0.14, alpha: 1)
        }
        return UIColor(red: 0.99, green: 0.97, blue: 0.99, alpha: 1)
    })

    static let onboardingBorder = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            if traits.accessibilityContrast == .high {
                return UIColor(red: 0.57, green: 0.45, blue: 0.53, alpha: 1)
            }
            return UIColor(red: 0.45, green: 0.37, blue: 0.43, alpha: 1)
        }
        if traits.accessibilityContrast == .high {
            return UIColor(red: 0.36, green: 0.29, blue: 0.35, alpha: 1)
        }
        return UIColor(red: 0.60, green: 0.56, blue: 0.60, alpha: 1)
    })
}

// MARK: - Onboarding layout tokens

enum OnboardingLayout {
    static let screenMargin = DSSpacing.screenMarginLg
    static let contentMaxWidth: CGFloat = 620
    static let headerTopPadding: CGFloat = 8
    static let headerBottomPadding: CGFloat = 12
    static let sectionSpacing = DSSpacing.gapXl
    static let compactSpacing = DSSpacing.gapSm
    static let controlMinHeight: CGFloat = 52
    static let touchTarget: CGFloat = 44
    static let cardCornerRadius = DSRadius.surfaceLg
    static let buttonCornerRadius: CGFloat = 28
    static let avatarSize: CGFloat = 160
    static let profileAvatarContainerSize: CGFloat = 200
    static let childCardImageHeight: CGFloat = 150
    static let guideIconSize: CGFloat = 72
    static let codeSlotSpacing: CGFloat = 8
}
