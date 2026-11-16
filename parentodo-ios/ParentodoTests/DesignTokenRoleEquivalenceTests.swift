import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Pins the Figma role tokens (DSColor) to the legacy onboarding*/parentodo* colors they
// replace, so the step-2 migration can swap call sites without a visible change. Step 2
// rewrites this file to fixed hex expectations when the legacy symbols are deleted.
@Suite("Design token role equivalence")
struct DesignTokenRoleEquivalenceTests {
    private struct Twin {
        let role: String
        let legacy: String
        let new: Color
        let old: Color
        /// Legacy colors defined without an increased-contrast variant keep the light value
        /// there, so the role is compared in light only where the legacy value differs on purpose.
        var highContrast = true
    }

    private static let twins: [Twin] = [
        Twin(role: "inkHeading", legacy: "onboardingHeadingText", new: DSColor.inkHeading, old: .onboardingHeadingText),
        Twin(role: "inkBody", legacy: "onboardingBodyText", new: DSColor.inkBody, old: .onboardingBodyText),
        Twin(role: "inkSecondary", legacy: "onboardingSecondaryText", new: DSColor.inkSecondary, old: .onboardingSecondaryText),
        Twin(role: "inkSecondary", legacy: "onboardingPrimaryActionDisabledForeground", new: DSColor.inkSecondary, old: .onboardingPrimaryActionDisabledForeground),
        Twin(role: "inkSecondary", legacy: "onboardingMutedInk", new: DSColor.inkSecondary, old: .onboardingMutedInk),
        Twin(role: "inkSecondary", legacy: "parentodoTextSecondary", new: DSColor.inkSecondary, old: .parentodoTextSecondary),
        Twin(role: "inkSecondary", legacy: "onboardingControlBorder", new: DSColor.inkSecondary, old: .onboardingControlBorder),
        // parentodoText and parentodoTextWarm have no high-contrast variant, so they stay light only.
        Twin(role: "inkHeading", legacy: "parentodoText", new: DSColor.inkHeading, old: .parentodoText, highContrast: false),
        Twin(role: "inkBody", legacy: "parentodoTextWarm", new: DSColor.inkBody, old: .parentodoTextWarm, highContrast: false),
        Twin(role: "inkOnPrimary", legacy: "onboardingPrimaryActionForeground", new: DSColor.inkOnPrimary, old: .onboardingPrimaryActionForeground),
        Twin(role: "inkAccent", legacy: "onboardingError", new: DSColor.inkAccent, old: .onboardingError),
        Twin(role: "inkHero", legacy: "onboardingHeroInk", new: DSColor.inkHero, old: .onboardingHeroInk),
        Twin(role: "inkOnPhoto", legacy: "onboardingPhotoInk", new: DSColor.inkOnPhoto, old: .onboardingPhotoInk),
        Twin(role: "fillPrimary", legacy: "onboardingPrimaryActionBackground", new: DSColor.fillPrimary, old: .onboardingPrimaryActionBackground),
        Twin(role: "fillPrimary", legacy: "parentodoPink", new: DSColor.fillPrimary, old: .parentodoPink),
        Twin(role: "fillPrimary", legacy: "parentodoPinkButton", new: DSColor.fillPrimary, old: .parentodoPinkButton),
        // The role keeps the disabled fill flat in high contrast; onboardingBorder darkens to #9E9E9E there.
        Twin(role: "fillPrimaryDisabled", legacy: "onboardingBorder", new: DSColor.fillPrimaryDisabled, old: .onboardingBorder, highContrast: false),
        Twin(role: "fillMuted", legacy: "onboardingFillMuted", new: DSColor.fillMuted, old: .onboardingFillMuted),
        Twin(role: "fillMuted", legacy: "onboardingPrimaryActionDisabledBackground", new: DSColor.fillMuted, old: .onboardingPrimaryActionDisabledBackground),
        Twin(role: "fillSuccess", legacy: "onboardingComplete", new: DSColor.fillSuccess, old: .onboardingComplete),
        Twin(role: "fillCream", legacy: "onboardingCream", new: DSColor.fillCream, old: .onboardingCream),
        Twin(role: "fillTag", legacy: "onboardingTagSurface", new: DSColor.fillTag, old: .onboardingTagSurface),
        Twin(role: "surfacePage", legacy: "onboardingSurface", new: DSColor.surfacePage, old: .onboardingSurface),
        Twin(role: "surfacePage", legacy: "onboardingSurfaceElevated", new: DSColor.surfacePage, old: .onboardingSurfaceElevated),
        Twin(role: "surfacePage", legacy: "parentodoBg", new: DSColor.surfacePage, old: .parentodoBg),
        Twin(role: "surfacePage", legacy: "parentodoCardBg", new: DSColor.surfacePage, old: .parentodoCardBg),
        // parentodoWarmBg is a fixed Color(red:green:blue:), so it is light only.
        Twin(role: "surfaceHero", legacy: "parentodoWarmBg", new: DSColor.surfaceHero, old: .parentodoWarmBg, highContrast: false),
        Twin(role: "strokeSelection", legacy: "onboardingSelectionBorder", new: DSColor.strokeSelection, old: .onboardingSelectionBorder),
        Twin(role: "strokeSelection", legacy: "parentodoPinkDark", new: DSColor.strokeSelection, old: .parentodoPinkDark),
    ]

    private func rgba(_ color: Color, _ traits: UITraitCollection) -> [Int] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { Int(($0 * 255).rounded()) }
    }

    @Test("each role resolves to its legacy twin in light and light + increased contrast")
    @MainActor func rolesMatchLegacyTwins() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let high = UITraitCollection(traitsFrom: [light, UITraitCollection(accessibilityContrast: .high)])
        for twin in Self.twins {
            #expect(rgba(twin.new, light) == rgba(twin.old, light), "\(twin.role) vs \(twin.legacy) in light")
            if twin.highContrast {
                #expect(rgba(twin.new, high) == rgba(twin.old, high), "\(twin.role) vs \(twin.legacy) in light + high contrast")
            }
        }
    }

    @Test("inkOnPhoto stays fixed in every trait")
    @MainActor func photoInkIsFixed() {
        let traits = [
            UITraitCollection(userInterfaceStyle: .dark),
            UITraitCollection(accessibilityContrast: .high),
            UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: .dark), UITraitCollection(accessibilityContrast: .high)]),
        ]
        let light = rgba(DSColor.inkOnPhoto, UITraitCollection(userInterfaceStyle: .light))
        for trait in traits {
            #expect(rgba(DSColor.inkOnPhoto, trait) == light)
        }
    }

    @Test("old purple names alias the Figma roles")
    @MainActor func aliasesResolveToRoles() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let pairs: [(String, Color, Color)] = [
            ("contentPrimaryDefaultColor", DSColor.contentPrimaryDefaultColor, DSColor.inkBody),
            ("interactivePrimaryHoverColor", DSColor.interactivePrimaryHoverColor, DSColor.fillPrimaryHover),
            ("interactiveSecondaryHoverColor", DSColor.interactiveSecondaryHoverColor, DSColor.fillMutedWarmHover),
            ("contentOnPrimaryDisabledColor", DSColor.contentOnPrimaryDisabledColor, DSColor.inkSecondary),
            ("borderErrorDefaultColor", DSColor.borderErrorDefaultColor, DSColor.inkAccent),
            ("surfaceOverlayDefaultColor", DSColor.surfaceOverlayDefaultColor, DSColor.surfacePage),
        ]
        for (name, alias, role) in pairs {
            #expect(rgba(alias, light) == rgba(role, light), "\(name)")
        }
    }
}
