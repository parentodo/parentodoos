import SwiftUI
import Testing
import UIKit
@testable import Parentodo

@Suite("DS text metrics")
struct DSTextMetricsTests {
    /// Spec §4: size / line height in points, and the default ink.
    private static func spec(_ role: DSTextRole) -> (size: CGFloat, lineHeight: CGFloat, ink: DSInk) {
        switch role {
        case .displayValue: (48, 76.8, .heading)
        case .displayBrand: (40, 48, .brand)
        case .displayBrandLarge: (44, 52.8, .brand)
        case .titlePage: (20, 24, .heading)
        case .titleSection: (20, 32, .heading)
        case .titleDetail: (24, 33.6, .body)
        case .titleCard: (18, 21.6, .body)
        case .body: (16, 25.6, .body)
        case .bodySmall: (14, 22.4, .body)
        case .caption: (12, 19.2, .body)
        case .captionTag: (12, 17.4, .heading)
        }
    }

    // A missing face falls back to the system font, and every metric below would then be
    // computed from the wrong line height while still looking plausible.
    @Test("the Zen Maru face of every role is bundled", arguments: DSTextRole.allCases)
    func faceResolves(_ role: DSTextRole) throws {
        let name = DSFontConfig.postScriptName(from: role.config.weight)
        let font = try #require(UIFont(name: name, size: role.config.size), "\(name) is registered")
        #expect(font.fontName == name)
    }

    @Test("size, line height and default ink match spec §4 at the default text size", arguments: DSTextRole.allCases)
    func matchesSpec(_ role: DSTextRole) {
        let expected = Self.spec(role)
        let metrics = DSTextMetrics.resolve(role, category: .large)
        #expect(metrics.pointSize == expected.size)
        #expect(abs(metrics.lineHeight - expected.lineHeight) < 0.01)
        #expect(role.defaultInk == expected.ink)
    }

    @Test("one line occupies exactly the Figma line height", arguments: DSTextRole.allCases)
    func oneLineHeight(_ role: DSTextRole) throws {
        let metrics = DSTextMetrics.resolve(role, category: .large)
        let name = DSFontConfig.postScriptName(from: role.config.weight)
        let natural = try #require(UIFont(name: name, size: metrics.pointSize)).lineHeight
        #expect(abs(natural + metrics.verticalInset * 2 - metrics.lineHeight) < 0.01)
        #expect(metrics.lineSpacing == max(0, metrics.lineHeight - natural))
    }

    // Zen Maru's own line is about 1.448 x size, so 1.6 roles add space and 1.2 roles cannot.
    @Test("loose roles add line spacing, tight roles shrink the box instead")
    func looseAndTight() {
        let body = DSTextMetrics.resolve(.body, category: .large)
        #expect(body.lineSpacing > 2 && body.lineSpacing < 3)
        #expect(body.verticalInset > 0)
        let title = DSTextMetrics.resolve(.titlePage, category: .large)
        #expect(title.lineSpacing == 0)
        #expect(title.verticalInset < -2 && title.verticalInset > -3)
    }

    @Test("Dynamic Type scales the size and keeps the line-height ratio", arguments: DSTextRole.allCases)
    func dynamicType(_ role: DSTextRole) {
        let regular = DSTextMetrics.resolve(role, category: .large)
        let large = DSTextMetrics.resolve(role, category: .accessibilityExtraExtraExtraLarge)
        #expect(large.pointSize > regular.pointSize)
        #expect(abs(large.lineHeight / large.pointSize - role.config.lineHeight) < 0.001)
    }

    @Test("every ink resolves to its spec §3.1 color")
    @MainActor func inks() {
        let spec: [(DSInk, Int)] = [
            (.heading, 0x616161), (.body, 0x7D6E6A), (.secondary, 0x666666), (.onPrimary, 0x242424),
            (.onSuccess, 0x242424), (.accent, 0xC5031A), (.hero, 0x503F36), (.input, 0x333333),
            (.brand, 0xFFAAAA)
        ]
        for (ink, hex) in spec {
            #expect(DSRGB(ink.color) == DSRGB(hex: hex), "\(ink)")
        }
    }
}
