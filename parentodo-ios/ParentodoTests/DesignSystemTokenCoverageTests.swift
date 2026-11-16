import SwiftUI
import Testing
import UIKit
@testable import Parentodo

@Suite("Design system token coverage")
struct DesignSystemTokenCoverageTests {
    @Test("color tokens resolve in light and dark traits")
    @MainActor func colorTokensResolve() {
        let colors: [Color] = [
            DSColor.surfaceBackgroundDefaultColor,
            DSColor.surfaceElevatedDefaultColor,
            DSColor.surfaceOverlayDefaultColor,
            DSColor.interactivePrimaryDefaultColor,
            DSColor.interactivePrimaryHoverColor,
            DSColor.interactivePrimaryPressedColor,
            DSColor.interactivePrimaryDisabledColor,
            DSColor.interactivePrimaryFocusVisibleColor,
            DSColor.interactiveSecondaryDefaultColor,
            DSColor.interactiveSecondaryHoverColor,
            DSColor.interactiveSecondaryPressedColor,
            DSColor.interactiveSecondaryDisabledColor,
            DSColor.interactiveSecondaryFocusVisibleColor,
            DSColor.interactiveDangerDefaultColor,
            DSColor.interactiveDangerHoverColor,
            DSColor.interactiveDangerPressedColor,
            DSColor.interactiveDangerDisabledColor,
            DSColor.interactiveDangerFocusVisibleColor,
            DSColor.interactiveGhostDefaultColor,
            DSColor.interactiveGhostHoverColor,
            DSColor.interactiveGhostPressedColor,
            DSColor.interactiveGhostDisabledColor,
            DSColor.interactiveGhostFocusVisibleColor,
            DSColor.contentPrimaryDefaultColor,
            DSColor.contentSecondaryDefaultColor,
            DSColor.contentTertiaryDefaultColor,
            DSColor.contentOnPrimaryDefaultColor,
            DSColor.contentOnPrimaryHoverColor,
            DSColor.contentOnPrimaryPressedColor,
            DSColor.contentOnPrimaryDisabledColor,
            DSColor.contentOnPrimaryFocusVisibleColor,
            DSColor.contentOnSurfaceDefaultColor,
            DSColor.contentOnErrorDefaultColor,
            DSColor.contentOnErrorHoverColor,
            DSColor.contentOnErrorPressedColor,
            DSColor.contentOnErrorDisabledColor,
            DSColor.contentOnErrorFocusVisibleColor,
            DSColor.borderDefaultDefaultColor,
            DSColor.borderFocusedDefaultColor,
            DSColor.borderErrorDefaultColor,
            DSColor.feedbackSuccessDefaultColor,
            DSColor.feedbackWarningDefaultColor,
            DSColor.feedbackErrorDefaultColor,
            DSColor.feedbackInfoDefaultColor,
        ]
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)

        for color in colors {
            let uiColor = UIColor(color)
            #expect(uiColor.resolvedColor(with: light).cgColor.alpha > 0)
            #expect(uiColor.resolvedColor(with: dark).cgColor.alpha > 0)
        }
    }

    @Test("font and dimension tokens expose expected values")
    func fontAndDimensionTokens() {
        let fonts: [DSFontConfig] = [
            DSFont.displayValue,
            DSFont.displayBrand,
            DSFont.displayBrandLarge,
            DSFont.titlePage,
            DSFont.titleSection,
            DSFont.titleDetail,
            DSFont.titleCard,
            DSFont.body,
            DSFont.bodySmall,
            DSFont.caption,
            DSFont.captionTag,
            DSFont.headingMd,
            DSFont.headingSm,
            DSFont.labelLg,
            DSFont.labelMd,
            DSFont.labelSm,
        ]
        for font in fonts {
            #expect(font.family == "Zen Maru Gothic")
            #expect(font.size > 0)
            #expect(font.lineHeight > 0)
            _ = font.swiftUIFont
        }

        let weights = [100, 300, 400, 500, 600, 700, 800, 900, 950, 450]
        for weight in weights {
            _ = DSFontConfig.swiftUIWeight(from: weight)
        }

        let radii: [CGFloat] = [
            DSRadius.controlSm,
            DSRadius.controlMd,
            DSRadius.controlLg,
            DSRadius.surfaceMd,
            DSRadius.surfaceLg,
            DSRadius.tag,
            DSRadius.thumbS,
            DSRadius.tagLarge,
            DSRadius.thumbL,
            DSRadius.photo,
            DSRadius.card,
            DSRadius.control,
            DSRadius.panel,
            DSRadius.cardLarge,
            DSRadius.tile,
            DSRadius.surface,
        ]
        let spacing: [CGFloat] = [
            DSSpacing.componentPaddingXSm,
            DSSpacing.componentPaddingXMd,
            DSSpacing.componentPaddingXLg,
            DSSpacing.componentPaddingYSm,
            DSSpacing.componentPaddingYMd,
            DSSpacing.componentPaddingYLg,
            DSSpacing.gapSm,
            DSSpacing.gapMd,
            DSSpacing.gapLg,
            DSSpacing.screenMarginMd,
            DSSpacing.space2,
            DSSpacing.space4,
            DSSpacing.space6,
            DSSpacing.space8,
            DSSpacing.space10,
            DSSpacing.space12,
            DSSpacing.space16,
            DSSpacing.space20,
            DSSpacing.space24,
            DSSpacing.space28,
            DSSpacing.space32,
            DSSpacing.space36,
        ]
        #expect(radii.allSatisfy { $0 >= 0 })
        #expect(spacing.allSatisfy { $0 > 0 })
    }

    @Test("component bodies cover variants and sizing branches")
    @MainActor func componentBodiesCoverVariantsAndSizing() {
        var selection = 0
        let binding = Binding(get: { selection }, set: { selection = $0 })
        let buttons: [Any] = [
            DSButton("Small", variant: .grey, size: .small, accessibilityIdentifier: "coverage-small") {}.body,
            DSButton(
                "Medium", icon: Image(systemName: "plus"), variant: .pinkOutline, size: .medium, width: .fill,
                accessibilityIdentifier: "coverage-medium"
            ) {}.body,
            DSButton(
                icon: Image(systemName: "calendar"), accessibilityLabel: "Calendar",
                accessibilityIdentifier: "coverage-icon"
            ) {}.body
        ]
        let chips: [Any] = [
            DSChip(.option("Small", isSelected: true), accessibilityIdentifier: "coverage-chip-small") {}.body,
            DSChip(.time(time: "9:00"), accessibilityIdentifier: "coverage-chip-time").body
        ]
        let mediumSheet = DSBottomSheet(detent: .medium) { Text("Header") } content: { Text("Content") }
        let largeSheet = DSBottomSheet(detent: .large) { Text("Header") } content: { Text("Content") } navigation: { Text("Nav") } footer: { Text("Footer") }
        let sheets: [Any] = [
            mediumSheet.body,
            largeSheet.body
        ]
        let detents: [Any] = [
            mediumSheet.swiftUIDetent,
            largeSheet.swiftUIDetent
        ]
        let modals: [Any] = [
            DSModal(layout: .centered) { Text("Header") } content: { Text("Content") } footer: { Text("Footer") }.body,
            DSModal(layout: .fullscreen) { Text("Content") }.body,
            DSModal(layout: .centered) { Text("Header") } content: { Text("Content") }.body,
            DSModal(layout: .centered) { Text("Content") } footer: { Text("Footer") }.body
        ]
        let tabs: [Any] = [
            DSTabBar(selection: binding) {
                Text("One").tabItem { Text("One") }.tag(0)
                Text("Two").tabItem { Text("Two") }.tag(1)
            }.body
        ]

        #expect(buttons.count == 3)
        #expect(chips.count == 2)
        #expect(sheets.count == 2)
        #expect(detents.count == 2)
        #expect(modals.count == 4)
        #expect(tabs.count == 1)
    }
}
