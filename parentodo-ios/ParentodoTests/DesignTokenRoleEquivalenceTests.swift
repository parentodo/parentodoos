import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Pins each Figma role token (DSColor) to the values of the legacy onboarding*/parentodo* colors it
// replaced. The legacy symbols are deleted, so the expectations are fixed hex values taken from them.
@Suite("Design token role equivalence")
struct DesignTokenRoleEquivalenceTests {
    private struct Pin {
        let role: String
        let legacy: String
        let color: Color
        let light: UInt32
        /// nil where the legacy color had no high-contrast variant, or where the role deliberately
        /// differs there (fillPrimaryDisabled stays flat; onboardingBorder darkened to #9E9E9E).
        let highContrast: UInt32?
    }

    private static let pins: [Pin] = [
        Pin(role: "inkHeading", legacy: "onboardingHeadingText", color: DSColor.inkHeading, light: 0x616161, highContrast: 0x242424),
        Pin(role: "inkHeading", legacy: "parentodoText", color: DSColor.inkHeading, light: 0x616161, highContrast: nil),
        Pin(role: "inkBody", legacy: "onboardingBodyText", color: DSColor.inkBody, light: 0x7D6E6A, highContrast: 0x503F36),
        Pin(role: "inkBody", legacy: "parentodoTextWarm", color: DSColor.inkBody, light: 0x7D6E6A, highContrast: nil),
        Pin(role: "inkSecondary", legacy: "onboardingSecondaryText", color: DSColor.inkSecondary, light: 0x666666, highContrast: 0x404040),
        Pin(role: "inkSecondary", legacy: "onboardingPrimaryActionDisabledForeground", color: DSColor.inkSecondary, light: 0x666666, highContrast: 0x404040),
        Pin(role: "inkSecondary", legacy: "onboardingMutedInk", color: DSColor.inkSecondary, light: 0x666666, highContrast: 0x404040),
        Pin(role: "inkSecondary", legacy: "parentodoTextSecondary", color: DSColor.inkSecondary, light: 0x666666, highContrast: 0x404040),
        Pin(role: "inkSecondary", legacy: "onboardingControlBorder", color: DSColor.inkSecondary, light: 0x666666, highContrast: 0x404040),
        Pin(role: "inkOnPrimary", legacy: "onboardingPrimaryActionForeground", color: DSColor.inkOnPrimary, light: 0x242424, highContrast: 0x000000),
        Pin(role: "inkAccent", legacy: "onboardingError", color: DSColor.inkAccent, light: 0xC5031A, highContrast: 0x92020C),
        Pin(role: "inkHero", legacy: "onboardingHeroInk", color: DSColor.inkHero, light: 0x503F36, highContrast: 0x221109),
        Pin(role: "inkOnPhoto", legacy: "onboardingPhotoInk", color: DSColor.inkOnPhoto, light: 0x7D6E6A, highContrast: 0x7D6E6A),
        Pin(role: "fillPrimary", legacy: "onboardingPrimaryActionBackground", color: DSColor.fillPrimary, light: 0xFFAAAA, highContrast: 0xFF9C9C),
        Pin(role: "fillPrimary", legacy: "parentodoPink", color: DSColor.fillPrimary, light: 0xFFAAAA, highContrast: 0xFF9C9C),
        Pin(role: "fillPrimary", legacy: "parentodoPinkButton", color: DSColor.fillPrimary, light: 0xFFAAAA, highContrast: 0xFF9C9C),
        Pin(role: "fillPrimaryDisabled", legacy: "onboardingBorder", color: DSColor.fillPrimaryDisabled, light: 0xE3E3E3, highContrast: nil),
        Pin(role: "fillMuted", legacy: "onboardingFillMuted", color: DSColor.fillMuted, light: 0xF7F7F7, highContrast: 0xE9E9E9),
        Pin(role: "fillMuted", legacy: "onboardingPrimaryActionDisabledBackground", color: DSColor.fillMuted, light: 0xF7F7F7, highContrast: 0xE9E9E9),
        Pin(role: "fillSuccess", legacy: "onboardingComplete", color: DSColor.fillSuccess, light: 0x80DC61, highContrast: 0x4FA832),
        Pin(role: "fillCream", legacy: "onboardingCream", color: DSColor.fillCream, light: 0xF8F6EC, highContrast: 0xF8F6EC),
        Pin(role: "fillTag", legacy: "onboardingTagSurface", color: DSColor.fillTag, light: 0xFFF0EE, highContrast: 0xFFE6E3),
        Pin(role: "surfacePage", legacy: "onboardingSurface", color: DSColor.surfacePage, light: 0xFFFFFF, highContrast: 0xFFFFFF),
        Pin(role: "surfacePage", legacy: "onboardingSurfaceElevated", color: DSColor.surfacePage, light: 0xFFFFFF, highContrast: 0xFFFFFF),
        Pin(role: "surfacePage", legacy: "parentodoBg", color: DSColor.surfacePage, light: 0xFFFFFF, highContrast: 0xFFFFFF),
        Pin(role: "surfacePage", legacy: "parentodoCardBg", color: DSColor.surfacePage, light: 0xFFFFFF, highContrast: 0xFFFFFF),
        Pin(role: "surfaceHero", legacy: "parentodoWarmBg", color: DSColor.surfaceHero, light: 0xF2EDE8, highContrast: nil),
        Pin(role: "strokeSelection", legacy: "onboardingSelectionBorder", color: DSColor.strokeSelection, light: 0xFF8484, highContrast: 0xC5031A),
        Pin(role: "strokeSelection", legacy: "parentodoPinkDark", color: DSColor.strokeSelection, light: 0xFF8484, highContrast: 0xC5031A),
        // Selection and completion glyphs: spec light value, Increase Contrast keeps parentodoPinkDark's #C5031A.
        Pin(role: "iconPrimary", legacy: "parentodoPinkDark glyph", color: DSColor.iconPrimary, light: 0xFFAAAA, highContrast: 0xC5031A),
        // D-25: every disabled primary action draws this label on this fill.
        Pin(role: "inkSecondary", legacy: "D-25 disabled label", color: DSColor.inkSecondary, light: 0x666666, highContrast: 0x404040),
        Pin(role: "fillPrimaryDisabled", legacy: "D-25 disabled fill", color: DSColor.fillPrimaryDisabled, light: 0xE3E3E3, highContrast: 0xE3E3E3),
        // The light values are the spec's (intended change); high contrast keeps onboardingBorder's #9E9E9E.
        Pin(role: "strokeControl", legacy: "onboardingBorder", color: DSColor.strokeControl, light: 0xF7F7F7, highContrast: 0x9E9E9E),
        Pin(role: "strokeDivider", legacy: "onboardingBorder", color: DSColor.strokeDivider, light: 0xF5F4ED, highContrast: 0x9E9E9E),
        Pin(role: "strokeCheckOff", legacy: "onboardingBorder", color: DSColor.strokeCheckOff, light: 0xDFDADA, highContrast: 0x9E9E9E),
    ]

    private func rgba(_ color: Color, _ traits: UITraitCollection) -> [Int] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { Int(($0 * 255).rounded()) }
    }

    private func hex(_ value: UInt32) -> [Int] {
        [Int(value >> 16) & 0xFF, Int(value >> 8) & 0xFF, Int(value) & 0xFF, 255]
    }

    @Test("each role resolves to the value of the legacy color it replaced")
    @MainActor func rolesMatchLegacyValues() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let high = UITraitCollection(traitsFrom: [light, UITraitCollection(accessibilityContrast: .high)])
        for pin in Self.pins {
            #expect(rgba(pin.color, light) == hex(pin.light), "\(pin.role) vs \(pin.legacy) in light")
            if let highContrast = pin.highContrast {
                #expect(
                    rgba(pin.color, high) == hex(highContrast),
                    "\(pin.role) vs \(pin.legacy) in light + high contrast"
                )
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
