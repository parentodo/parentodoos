import SwiftUI

// The only capsule button (spec §6.1, §6.2). Variant picks colors, Size picks metrics, the
// init picks the content shape. Disabled comes only from `.disabled(_:)`, and colors only
// from `DSButtonPalette`: there is no color parameter.
//
//   DSButton("次へ", accessibilityIdentifier: "dual-next") { onNext() }
//       .disabled(!canAdvance)
//   DSButton("解除", variant: .greyAccent, size: .row, accessibilityIdentifier: "member-unassign") { ... }
//   DSButton(icon: Image("calendar"), accessibilityLabel: "日付", variant: .grey, size: .small,
//            accessibilityIdentifier: "todo-row-calendar") { ... }

struct DSButton: View {
    /// Spec §6.1 variants. Flat, so `allCases` drives the render matrix.
    enum Variant: CaseIterable, Sendable {
        /// Primary action. fill.primary / ink.onPrimary. Disabled per D-25.
        case pink
        /// Secondary emphasis. fill.mutedWarm / ink.accent (D-29, D-35).
        case pinkLight
        /// Transparent with a 2pt fill.primary line / ink.accent.
        case pinkOutline
        /// Transparent / ink.accent.
        case pinkText
        /// Secondary and row actions 「編集」「詳細」. fill.muted / ink.body.
        case grey
        /// Dialog secondary. fill.muted / ink.heading.
        case greyHeading
        /// Dialog 「いいえ」. fill.muted / ink.secondary.
        case greyQuiet
        /// 「解除」「削除」 and dialog destructive. fill.muted / ink.accent (D-07, D-29).
        case greyAccent
        /// Transparent / ink.secondary.
        case greyText
    }

    /// Spec §6.1 and §6.2 sizes. Icon-only renders a square of the size's height.
    enum Size: CaseIterable, Sendable {
        /// L, 52. Bottom bar, dialog, sheet.
        case large
        /// M, 44.
        case medium
        /// M in the expansion panel, 72x48.
        case panel
        /// S, 32. Also the 32pt grey icon button of §6.6.
        case small
        /// §6.2 grey capsule row action, 64x40.
        case row
    }

    enum Width: Sendable {
        /// Content width plus padding.
        case hug
        /// Fills the proposed width (bottom bar halves, dialog buttons).
        case fill
    }

    enum Content {
        case text(String)
        case icon(Image, accessibilityLabel: String)
        case iconText(Image, String)
    }

    private let content: Content
    private let variant: Variant
    private let size: Size
    private let width: Width
    private let accessibilityIdentifier: String
    private let action: () -> Void

    init(
        _ title: String,
        icon: Image? = nil,
        variant: Variant = .pink,
        size: Size = .large,
        width: Width = .hug,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) {
        self.content = icon.map { .iconText($0, title) } ?? .text(title)
        self.variant = variant
        self.size = size
        self.width = width
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    init(
        icon: Image,
        accessibilityLabel: String,
        variant: Variant = .pink,
        size: Size = .large,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) {
        self.content = .icon(icon, accessibilityLabel: accessibilityLabel)
        self.variant = variant
        self.size = size
        self.width = .hug
        self.accessibilityIdentifier = accessibilityIdentifier
        self.action = action
    }

    var body: some View {
        // The style draws the whole face from `content`, so the system label stays empty and
        // the accessibility label is set here.
        Button(action: action) { EmptyView() }
            .buttonStyle(DSButtonStyle(content: content, variant: variant, size: size, width: width))
            .accessibilityLabel(content.accessibilityLabel)
            .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// Maps the system's press and the environment's enabled flag to `DSControlState`. A custom
/// style, so SwiftUI applies none of its own disabled dimming (D-25).
private struct DSButtonStyle: ButtonStyle {
    let content: DSButton.Content
    let variant: DSButton.Variant
    let size: DSButton.Size
    let width: DSButton.Width
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> DSButtonFace {
        DSButtonFace(
            content: content, variant: variant, size: size, width: width,
            state: DSControlState(isEnabled: isEnabled, isPressed: configuration.isPressed)
        )
    }
}

/// The pixels of a capsule button in one explicit state. `DSButton`'s style and the catalog
/// specimens draw it; screens use `DSButton`.
struct DSButtonFace: View {
    let content: DSButton.Content
    let variant: DSButton.Variant
    let size: DSButton.Size
    let width: DSButton.Width
    let state: DSControlState

    private var paint: DSButtonPaint { DSButtonPalette.paint(variant, state) }
    private var metrics: DSButton.Size.Metrics { size.metrics }

    var body: some View {
        label
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: metrics.height, maxWidth: width == .fill ? .infinity : nil, minHeight: metrics.height)
            .dsSurface(.capsule(fill: paint.fill, feltWidth: metrics.feltWidth, line: paint.line))
            .contentShape(Capsule())
            .opacity(paint.opacity)
    }

    @ViewBuilder private var label: some View {
        switch content {
        case let .text(title):
            Text(title).dsText(metrics.textRole, ink: paint.label)
        case let .icon(image, _):
            glyph(image)
        case let .iconText(image, title):
            HStack(spacing: DSSpacing.space8) {
                glyph(image)
                Text(title).dsText(metrics.textRole, ink: paint.label)
            }
        }
    }

    private var horizontalPadding: CGFloat {
        switch content {
        case .text: metrics.padding
        case .icon: .zero
        case .iconText: metrics.iconTextPadding
        }
    }

    private func glyph(_ image: Image) -> some View {
        image
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: metrics.glyph, height: metrics.glyph)
            .foregroundStyle(paint.label.color)
            .accessibilityHidden(true)
    }
}

extension DSButton.Content {
    var accessibilityLabel: String {
        switch self {
        case let .text(title), let .iconText(_, title): title
        case let .icon(_, accessibilityLabel): accessibilityLabel
        }
    }
}

extension DSButton.Size {
    struct Metrics: Equatable {
        let height: CGFloat
        let padding: CGFloat
        let iconTextPadding: CGFloat
        let glyph: CGFloat
        let textRole: DSTextRole
        let feltWidth: CGFloat
    }

    var metrics: Metrics {
        switch self {
        case .large:
            Metrics(
                height: DSControlHeight.field, padding: DSSpacing.space24, iconTextPadding: DSSpacing.space20,
                glyph: DSGlyphSize.regular, textRole: .body, feltWidth: DSFeltWidth.capsule
            )
        case .medium:
            Metrics(
                height: DSControlHeight.capsuleMedium, padding: DSSpacing.space16,
                iconTextPadding: DSSpacing.space16, glyph: DSGlyphSize.regular, textRole: .body,
                feltWidth: DSFeltWidth.capsule
            )
        case .panel:
            Metrics(
                height: DSControlHeight.capsulePanel, padding: DSSpacing.space20,
                iconTextPadding: DSSpacing.space20, glyph: DSGlyphSize.regular, textRole: .body,
                feltWidth: DSFeltWidth.panelButton
            )
        case .small:
            Metrics(
                height: DSControlHeight.iconButton, padding: DSSpacing.space12,
                iconTextPadding: DSSpacing.space12, glyph: DSGlyphSize.small, textRole: .bodySmall,
                feltWidth: DSFeltWidth.card
            )
        case .row:
            Metrics(
                height: DSControlHeight.greyCapsule, padding: DSSpacing.space16,
                iconTextPadding: DSSpacing.space16, glyph: DSGlyphSize.regular, textRole: .body,
                feltWidth: DSFeltWidth.capsule
            )
        }
    }
}

#if DEBUG
#Preview("DSButton") {
    ScrollView { DSCatalogSheet(component: .button) }
}
#endif
