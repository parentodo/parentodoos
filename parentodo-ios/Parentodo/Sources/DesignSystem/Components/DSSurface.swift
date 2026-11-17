import SwiftUI

// Every filled or outlined DS component describes its background as one `DSSurface` and paints
// it with `.dsSurface(_:)`. Nothing else in Components draws a fill, a border or a shadow.
//
// The surface is painted as a background only, so the layout size stays the node size and the
// felt edge of D-28 is drawn outside it. A component must not clip outside its `.dsSurface`
// call, or that overflow is cut.

/// Whether surfaces draw the D-28 felt edge. On everywhere (D-28 makes it mandatory); `.off`
/// is the plain painter, for comparison captures. Scope it like a button style.
enum DSFelt: CaseIterable, Sendable {
    case off, on
}

extension EnvironmentValues {
    @Entry var dsFelt: DSFelt = .on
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
        case felt(width: CGFloat, brush: FeltSurface.Brush = .oi)
        /// Felt brush in its own color around a fill that may be transparent (input row,
        /// segment cell, option chip, member card, avatar ring). `width` is the brush. Without
        /// felt it is an inside stroke `plain` wide, the width the brush reads as on screen.
        case feltOutline(color: Color, width: CGFloat, plain: CGFloat, brush: FeltSurface.Brush = .oi)
        /// A straight line that is never felted (pink outline, focus, error, check-off ring).
        case line(color: Color, width: CGFloat)

        /// A solid ring `width` wide inside the node, with a felt brush of the same width on its outer
        /// edge (avatar, check). The component insets its content by the ring, so the ring is drawn
        /// with or without felt.
        case feltRing(color: Color, width: CGFloat, brush: FeltSurface.Brush = .oi)

        /// Spec §2: the white ring of an avatar, photo or check is the Witch house brush.
        static func photoRing(_ width: CGFloat) -> Self {
            .feltRing(color: DSColor.strokePhoto, width: width, brush: .witchHouse)
        }

        /// Spec §3 `stroke.control`: a 4pt brush that reads as 1.5pt (§6.9, §6.16 PNG rows).
        static let controlOutline = Self.feltOutline(
            color: DSColor.strokeControl, width: DSFeltWidth.control, plain: DSLineWidth.controlOutline
        )
    }

    let shape: Shape
    let fill: Color?
    let edge: Edge?
    let shadow: DSShadowRole?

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
    static let page = DSSurface(shape: .rounded(0), fill: DSColor.surfacePage)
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
    /// §6.5 child-count card: the photo is the card, so only the D-10 selection ring is drawn.
    /// It is painted over the photo, as an overlay.
    static func childCount(isSelected: Bool) -> DSSurface {
        DSSurface(
            shape: .rounded(DSRadius.surface), fill: nil,
            edge: isSelected ? .line(color: DSColor.strokeSelection, width: DSLineWidth.emphasis) : nil
        )
    }
    /// §6.5 settings 「期間表示」 group.
    static let group = DSSurface(shape: .rounded(DSRadius.panel), fill: nil)
    /// §6.14 filter panel.
    static let filterPanel = DSSurface(
        shape: .rounded(DSRadius.panel), fill: DSColor.surfacePage,
        edge: .felt(width: DSFeltWidth.dialog), shadow: .dialog
    )
    /// §6.6 row divider: a `stroke.divider` bar across the full width.
    static let divider = DSSurface(shape: .rounded(0), fill: DSColor.strokeDivider)
    /// §6.13 backdrop behind a dialog.
    static let scrim = DSSurface(shape: .rounded(0), fill: DSScrim.color)
    /// §6.11 92pt header.
    static let header = DSSurface(
        shape: .rounded(0), fill: DSColor.surfacePage, edge: .felt(width: DSFeltWidth.header)
    )
    /// §6.10 tab bar.
    static let tabBar = DSSurface(
        shape: .rounded(0), fill: DSColor.surfacePage,
        edge: .felt(width: DSFeltWidth.tabBar), shadow: .tabBar
    )
    /// §6.13 dialog.
    static let dialog = DSSurface(
        shape: .rounded(DSRadius.surface), fill: DSColor.surfacePage,
        edge: .felt(width: DSFeltWidth.dialog), shadow: .dialog
    )
    /// §6.3 tag.
    static let tag = DSSurface(
        shape: .rounded(DSRadius.tagLarge), fill: DSColor.fillTag,
        edge: .felt(width: DSFeltWidth.tag, brush: .shoegaze)
    )
    /// §6.7 circular photo: placeholder ground and a white ring `ring` wide.
    static func avatar(ring: CGFloat) -> DSSurface {
        DSSurface(shape: .capsule, fill: DSColor.fillAvatarPlaceholder, edge: .photoRing(ring))
    }

    /// §6.12 bottom action bar. `raised` adds `shadow.tabBar` (selection mode).
    static func actionBar(raised: Bool) -> DSSurface {
        DSSurface(
            shape: .rounded(0), fill: DSColor.surfacePage,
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

    /// §6.7 square thumbnail: placeholder ground and a 1pt white border.
    static func thumbnail(radius: CGFloat) -> DSSurface {
        DSSurface(
            shape: .rounded(radius), fill: DSColor.fillAvatarPlaceholder,
            edge: .line(color: DSColor.strokePhoto, width: DSLineWidth.thumbnailBorder)
        )
    }

    /// §6.15 check circle and §6.7 badge. On or disabled: filled with a white ring `ring` wide.
    /// Off: a `stroke.checkOff` ring.
    static func checkCircle(isOn: Bool, isEnabled: Bool, ring: CGFloat = DSFeltWidth.avatar) -> DSSurface {
        guard isOn || !isEnabled else {
            return DSSurface(
                shape: .capsule, fill: nil, edge: .line(color: DSColor.strokeCheckOff, width: DSLineWidth.emphasis)
            )
        }
        return DSSurface(
            shape: .capsule, fill: isEnabled ? DSColor.fillPrimary : DSColor.fillControlDisabled,
            edge: .photoRing(ring)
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
            leading: index == 0 ? DSRadius.control : 0,
            trailing: index == count - 1 ? DSRadius.control : 0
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

// MARK: - Felt (D-28)

extension DSSurface {
    /// The felt this recipe draws, or nil when it has no felt edge: a `line`, or nothing to edge.
    var felt: FeltSurface? {
        switch edge {
        case let .felt(width, brush):
            guard let fill else { return nil }
            return FeltSurface(color: fill, shape: shape.felt, brushWidth: width, brush: brush, shadow: shadow?.felt)
        case let .feltOutline(color, width, _, brush), let .feltRing(color, width, brush):
            return FeltSurface(
                fill: fill, edge: color, shape: shape.felt, brushWidth: width, brush: brush, shadow: shadow?.felt
            )
        case .line, nil:
            return nil
        }
    }
}

private extension DSSurface.Shape {
    var felt: FeltSurface.Shape {
        switch self {
        case .capsule: .capsule
        case let .rounded(radius): .rounded(radius)
        case let .uneven(leading, trailing):
            .uneven(RectangleCornerRadii(
                topLeading: leading, bottomLeading: leading, bottomTrailing: trailing, topTrailing: trailing
            ))
        }
    }
}

private extension DSShadowRole {
    /// The Figma values as written. The felt rasterizer scales the blur itself.
    var felt: FeltShadow {
        FeltShadow(color: style.color, x: style.x, y: style.y, blur: style.blur, spread: style.spread)
    }
}
