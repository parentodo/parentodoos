import SwiftUI

// Every filled or outlined DS component describes its background as one `DSSurface` and paints
// it with `.dsSurface(_:)`. Nothing else in Components draws a fill, a border or a shadow.
//
// The surface is painted as a background only, so the layout size stays the node size and the
// felt edge of D-28 can later be drawn outside it. A component must not clip outside its
// `.dsSurface` call, or that overflow is cut.

/// Whether surfaces draw the D-28 felt edge. Scope it like a button style: app root, one
/// screen or one component.
enum DSFelt: CaseIterable, Sendable {
    case off, on
}

extension EnvironmentValues {
    @Entry var dsFelt: DSFelt = .off
}

struct DSSurface: Equatable, Sendable {
    enum Shape: Equatable, Sendable {
        case capsule
        case rounded(CGFloat)
        /// §6.9 segment cells: outer corners rounded, inner corners square.
        case uneven(leading: CGFloat, trailing: CGFloat)
    }

    enum Edge: Equatable, Sendable {
        /// Felt brush in the fill color. Without felt there is nothing beyond the fill.
        case felt(width: CGFloat)
        /// Felt brush in its own color around a fill that may be transparent (input row,
        /// segment cell, option chip, member card, avatar ring). `width` is the brush. Without
        /// felt it is an inside stroke `plain` wide, the width the brush reads as on screen.
        case feltOutline(color: Color, width: CGFloat, plain: CGFloat)
        /// A straight line that is never felted (pink outline, focus, error, check-off ring).
        case line(color: Color, width: CGFloat)

        /// Spec §3 `stroke.control`: a 4pt brush that reads as 1.5pt (§6.9, §6.16 PNG rows).
        static let controlOutline = Self.feltOutline(
            color: DSColor.strokeControl, width: DSFeltWidth.control, plain: DSLineWidth.controlOutline
        )
    }

    let shape: Shape
    let fill: Color?
    let edge: Edge?
    let shadow: DSShadowRole?

    // fileprivate: a screen cannot build an ad hoc surface, it takes a recipe below.
    fileprivate init(shape: Shape, fill: Color?, edge: Edge? = nil, shadow: DSShadowRole? = nil) {
        self.shape = shape
        self.fill = fill
        self.edge = edge
        self.shadow = shadow
    }
}

/// The spec §3.3 shadows.
enum DSShadowRole: CaseIterable, Sendable {
    case card, contentCard, dialog, tabBar, floatingButton

    var style: DSShadowStyle {
        switch self {
        case .card: DSShadow.card
        case .contentCard: DSShadow.contentCard
        case .dialog: DSShadow.dialog
        case .tabBar: DSShadow.tabBar
        case .floatingButton: DSShadow.floatingButton
        }
    }
}

// MARK: - Recipes (spec §6 surface tables)

extension DSSurface {
    /// §3.2 page ground: sheets, catalog sheets.
    static let page = DSSurface(shape: .rounded(DSRadius.zero), fill: DSColor.surfacePage)
    /// §6.5 main section card. Also the §6.18 toast.
    static let sectionCard = DSSurface(
        shape: .rounded(DSRadius.card), fill: DSColor.surfacePage,
        edge: .felt(width: DSFeltWidth.card), shadow: .card
    )
    /// §6.5 content card, 327x140.
    static let contentCard = DSSurface(
        shape: .rounded(DSRadius.cardLarge), fill: DSColor.surfacePage,
        edge: .felt(width: DSFeltWidth.contentCard), shadow: .contentCard
    )
    /// §6.5 member selection card, 152x160.
    static let memberCard = DSSurface(
        shape: .rounded(DSRadius.cardLarge), fill: DSColor.surfacePage,
        edge: .controlOutline
    )
    /// §6.5 settings 「期間表示」 group.
    static let group = DSSurface(shape: .rounded(DSRadius.panel), fill: nil)
    /// §6.11 92pt header.
    static let header = DSSurface(
        shape: .rounded(DSRadius.zero), fill: DSColor.surfacePage, edge: .felt(width: DSFeltWidth.header)
    )
    /// §6.10 tab bar.
    static let tabBar = DSSurface(
        shape: .rounded(DSRadius.zero), fill: DSColor.surfacePage,
        edge: .felt(width: DSFeltWidth.tabBar), shadow: .tabBar
    )
    /// §6.13 dialog.
    static let dialog = DSSurface(
        shape: .rounded(DSRadius.surface), fill: DSColor.surfacePage,
        edge: .felt(width: DSFeltWidth.dialog), shadow: .dialog
    )
    /// §6.3 tag.
    static let tag = DSSurface(
        shape: .rounded(DSRadius.tagLarge), fill: DSColor.fillTag, edge: .felt(width: DSFeltWidth.tag)
    )
    /// §6.7 circular photo: placeholder ground and white ring.
    static let avatar = DSSurface(
        shape: .capsule, fill: DSColor.fillAvatarPlaceholder,
        edge: .feltOutline(color: DSColor.strokePhoto, width: DSFeltWidth.avatar, plain: DSFeltWidth.avatar)
    )

    /// §6.12 bottom action bar. `raised` adds `shadow.tabBar` (selection mode).
    static func actionBar(raised: Bool) -> DSSurface {
        DSSurface(
            shape: .rounded(DSRadius.zero), fill: DSColor.surfacePage,
            edge: .felt(width: DSFeltWidth.capsule), shadow: raised ? .tabBar : nil
        )
    }

    /// §6.11 32pt white back circle. Over a photo it adds `shadow.floatingButton`.
    static func backCircle(onPhoto: Bool) -> DSSurface {
        DSSurface(
            shape: .capsule, fill: DSColor.surfacePage,
            edge: .felt(width: DSFeltWidth.toggle), shadow: onPhoto ? .floatingButton : nil
        )
    }

    /// §6.4 18pt add circle: `fill.primary`, or `fill.primarySoft` in settings.
    static func addCircle(soft: Bool) -> DSSurface {
        .capsule(fill: soft ? DSColor.fillPrimarySoft : DSColor.fillPrimary, feltWidth: DSFeltWidth.toggle)
    }

    /// §6.15 toggle track, 48x24.
    static func toggleTrack(isOn: Bool, isEnabled: Bool) -> DSSurface {
        guard isEnabled else { return .capsule(fill: DSColor.fillControlDisabled, feltWidth: DSFeltWidth.toggle) }
        return .capsule(fill: isOn ? DSColor.fillPrimary : DSColor.fillToggleOff, feltWidth: DSFeltWidth.toggle)
    }

    /// §6.15 check circle and §6.7 badge. On or disabled: filled with a white ring.
    /// Off: a `stroke.checkOff` ring.
    static func checkCircle(isOn: Bool, isEnabled: Bool) -> DSSurface {
        guard isOn || !isEnabled else {
            return DSSurface(
                shape: .capsule, fill: nil, edge: .line(color: DSColor.strokeCheckOff, width: DSLineWidth.emphasis)
            )
        }
        return DSSurface(
            shape: .capsule, fill: isEnabled ? DSColor.fillPrimary : DSColor.fillControlDisabled,
            edge: .feltOutline(color: DSColor.strokePhoto, width: DSFeltWidth.avatar, plain: DSFeltWidth.avatar)
        )
    }

    /// §6.8 date/option chip. Selected is a filled felt (D-30 changes only the label ink);
    /// unselected is `surface.page` with a `stroke.control` outline.
    static func optionChip(isSelected: Bool) -> DSSurface {
        guard isSelected else {
            return DSSurface(
                shape: .rounded(DSRadius.control), fill: DSColor.surfacePage,
                edge: .controlOutline
            )
        }
        return DSSurface(
            shape: .rounded(DSRadius.control), fill: DSColor.fillPrimary, edge: .felt(width: DSFeltWidth.control)
        )
    }

    /// §6.9 one cell of `count`. Only the outer corners of the end cells are rounded. A selected
    /// cell is a filled felt like the selected option chip.
    static func segmentCell(index: Int, count: Int, isSelected: Bool) -> DSSurface {
        let shape = Shape.uneven(
            leading: index == 0 ? DSRadius.control : DSRadius.zero,
            trailing: index == count - 1 ? DSRadius.control : DSRadius.zero
        )
        guard isSelected else {
            return DSSurface(
                shape: shape, fill: DSColor.surfacePage,
                edge: .controlOutline
            )
        }
        return DSSurface(shape: shape, fill: DSColor.fillPrimary, edge: .felt(width: DSFeltWidth.control))
    }

    /// §6.16 input row: no fill. Idle and disabled share the felt outline. Focus and error are
    /// straight 2pt lines. Disabled dims the whole row, which the field does, not the recipe.
    static func field(_ state: DSFieldState) -> DSSurface {
        let edge: Edge = switch state {
        case .idle, .disabled: .controlOutline
        case .focused: .line(color: DSColor.strokeFocus, width: DSLineWidth.emphasis)
        case .invalid: .line(color: DSInputPalette.errorStroke, width: DSLineWidth.emphasis)
        }
        return DSSurface(shape: .rounded(DSRadius.control), fill: nil, edge: edge)
    }

    /// Any capsule control. Without a fill there is nothing to felt, so only `line` is drawn.
    static func capsule(fill: Color?, feltWidth: CGFloat, line: Edge? = nil) -> DSSurface {
        DSSurface(shape: .capsule, fill: fill, edge: fill == nil ? line : .felt(width: feltWidth))
    }
}

// MARK: - Painting

extension View {
    /// Paints `surface` behind this view. Never changes layout size or hit area.
    func dsSurface(_ surface: DSSurface) -> some View {
        modifier(DSSurfaceModifier(surface: surface))
    }

    /// Turns the felt edge on or off for the surfaces below this view.
    func dsFelt(_ felt: DSFelt) -> some View {
        environment(\.dsFelt, felt)
    }
}

private struct DSSurfaceModifier: ViewModifier {
    let surface: DSSurface
    @Environment(\.dsFelt) private var felt

    func body(content: Content) -> some View {
        content.background {
            switch felt {
            case .off: plain
            // The felt lane replaces this branch for `.felt` edges. Until then `.on` is plain.
            case .on: plain
            }
        }
    }

    private var outline: DSSurfaceOutline { DSSurfaceOutline(shape: surface.shape) }

    private var plain: some View {
        ZStack {
            if let fill = surface.fill {
                filled(fill)
            }
            if let stroke = surface.edge?.plainStroke {
                outline.strokeBorder(stroke.color, lineWidth: stroke.width)
            }
        }
    }

    @ViewBuilder
    private func filled(_ fill: Color) -> some View {
        if let shadow = surface.shadow?.style {
            // SwiftUI's radius is half of Figma's blur (spec §3.3). Figma's spread has no equivalent.
            outline.fill(fill).shadow(color: shadow.color, radius: shadow.blur / 2, x: shadow.x, y: shadow.y)
        } else {
            outline.fill(fill)
        }
    }
}

private extension DSSurface.Edge {
    var plainStroke: (color: Color, width: CGFloat)? {
        switch self {
        case .felt: nil
        case let .feltOutline(color, _, plain): (color, plain)
        case let .line(color, width): (color, width)
        }
    }
}

private struct DSSurfaceOutline: InsettableShape {
    let shape: DSSurface.Shape
    var inset: CGFloat = .zero

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: inset, dy: inset)
        switch shape {
        case .capsule:
            // Circular arcs, as Figma draws them. `Capsule().path(in:)` leaves a straight stub
            // at each end, which shows on an outlined capsule.
            return Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2, style: .circular)
        case let .rounded(radius):
            return Path(roundedRect: rect, cornerRadius: max(radius - inset, .zero), style: .circular)
        case let .uneven(leading, trailing):
            let leading = max(leading - inset, .zero)
            let trailing = max(trailing - inset, .zero)
            return UnevenRoundedRectangle(
                topLeadingRadius: leading, bottomLeadingRadius: leading,
                bottomTrailingRadius: trailing, topTrailingRadius: trailing
            ).path(in: rect)
        }
    }

    func inset(by amount: CGFloat) -> Self {
        Self(shape: shape, inset: inset + amount)
    }
}
