import SwiftUI
import UIKit

// The one way to style text in a DS component: `.dsText(.body)` or
// `.dsText(.body, ink: .secondary)`. It sets the Zen Maru face, the role's Dynamic Type curve,
// the Figma line height and an ink.

/// Spec §4 type roles. Closed, so the pre-spec `DSFont` names cannot reach a component.
enum DSTextRole: CaseIterable, Sendable {
    case displayValue, displayBrand, displayBrandLarge
    case titlePage, titleSection, titleDetail, titleCard
    case body, bodySmall, caption, captionTag

    var config: DSFontConfig {
        switch self {
        case .displayValue: DSFont.displayValue
        case .displayBrand: DSFont.displayBrand
        case .displayBrandLarge: DSFont.displayBrandLarge
        case .titlePage: DSFont.titlePage
        case .titleSection: DSFont.titleSection
        case .titleDetail: DSFont.titleDetail
        case .titleCard: DSFont.titleCard
        case .body: DSFont.body
        case .bodySmall: DSFont.bodySmall
        case .caption: DSFont.caption
        case .captionTag: DSFont.captionTag
        }
    }

    /// The Dynamic Type curve the role scales on.
    var textStyle: Font.TextStyle {
        switch self {
        case .displayValue, .displayBrand, .displayBrandLarge: .largeTitle
        case .titleDetail: .title2
        case .titlePage, .titleSection: .title3
        case .titleCard: .headline
        case .body: .body
        case .bodySmall: .subheadline
        case .caption: .caption
        case .captionTag: .caption2
        }
    }

    /// Spec §4 "기본 색". A caller overrides it only where the spec names another ink.
    var defaultInk: DSInk {
        switch self {
        case .displayValue, .titlePage, .titleSection, .captionTag: .heading
        case .displayBrand, .displayBrandLarge: .brand
        case .titleDetail, .titleCard, .body, .bodySmall, .caption: .body
        }
    }
}

/// Text colors: the ink roles, plus the brand pink of §4 `display.brand`.
enum DSInk: CaseIterable, Sendable {
    case heading, body, secondary, onPrimary, onSuccess, accent, hero, input, onPhoto, brand

    var color: Color {
        switch self {
        case .heading: DSColor.inkHeading
        case .body: DSColor.inkBody
        case .secondary: DSColor.inkSecondary
        case .onPrimary: DSColor.inkOnPrimary
        case .onSuccess: DSColor.inkOnSuccess
        case .accent: DSColor.inkAccent
        case .hero: DSColor.inkHero
        case .input: DSColor.inkInput
        case .onPhoto: DSColor.inkOnPhoto
        case .brand: DSColor.fillPrimary
        }
    }
}

/// Type metrics of one role at one content size.
struct DSTextMetrics: Equatable {
    /// Scaled point size of the face.
    let pointSize: CGFloat
    /// Figma line height (size x multiplier), scaled.
    let lineHeight: CGFloat
    /// Extra space between wrapped lines. Zero for the 1.2 and 1.4 roles: Zen Maru's own line
    /// is 1.448 x size and SwiftUI cannot tighten below it, so those roles wrap looser than Figma.
    let lineSpacing: CGFloat
    /// Half the difference between the Figma line and the face's line, applied as vertical
    /// padding so one line lays out at exactly the Figma height. Negative for the 1.2 and 1.4
    /// roles: the layout box shrinks to the Figma node and the glyphs overflow it unclipped.
    let verticalInset: CGFloat

    static func resolve(_ role: DSTextRole, category: UIContentSizeCategory) -> Self {
        let config = role.config
        let pointSize = UIFontMetrics(forTextStyle: role.textStyle.uiTextStyle).scaledValue(
            for: config.size, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)
        )
        let face = UIFont(name: DSFontConfig.postScriptName(from: config.weight), size: pointSize)
        let lineHeight = pointSize * config.lineHeight
        let extra = lineHeight - (face ?? .systemFont(ofSize: pointSize)).lineHeight
        return Self(
            pointSize: pointSize, lineHeight: lineHeight, lineSpacing: max(.zero, extra), verticalInset: extra / 2
        )
    }
}

extension View {
    /// Font, line height and ink for a spec §4 role.
    func dsText(_ role: DSTextRole, ink: DSInk? = nil) -> some View {
        modifier(DSTextModifier(role: role, ink: ink ?? role.defaultInk))
    }
}

private struct DSTextModifier: ViewModifier {
    let role: DSTextRole
    let ink: DSInk
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var metrics: DSTextMetrics {
        DSTextMetrics.resolve(role, category: UIContentSizeCategory(dynamicTypeSize))
    }

    func body(content: Content) -> some View {
        content
            .font(.custom(
                DSFontConfig.postScriptName(from: role.config.weight),
                size: role.config.size,
                relativeTo: role.textStyle
            ))
            .lineSpacing(metrics.lineSpacing)
            .padding(.vertical, metrics.verticalInset)
            .foregroundStyle(ink.color)
    }
}

private extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        case .body: .body
        @unknown default: .body
        }
    }
}
