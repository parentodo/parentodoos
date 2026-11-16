import SwiftUI

// Paints a `DSSurface`. This is the only place a component fill, border or shadow is drawn,
// and the place the pending step 5 felt-wiring lane replaces the `.on` branch (D-28).

extension View {
    /// Paints `surface` behind this view. Never changes layout size or hit area. `bleed` lets the
    /// paint run on into the safe area at those edges (a bar pinned over the home indicator).
    func dsSurface(_ surface: DSSurface, bleed: Edge.Set = []) -> some View {
        modifier(DSSurfaceModifier(surface: surface, bleed: bleed))
    }

    /// Turns the felt edge on or off for the surfaces below this view.
    func dsFelt(_ felt: DSFelt) -> some View {
        environment(\.dsFelt, felt)
    }
}

private struct DSSurfaceModifier: ViewModifier {
    let surface: DSSurface
    let bleed: Edge.Set
    @Environment(\.dsFelt) private var felt

    func body(content: Content) -> some View {
        let painted = content.background {
            switch felt {
            case .off: plain
            // Wiring `.on` to `.feltSurface` is the pending step 5 felt-wiring lane. Until then `.on` is plain.
            case .on: plain
            }
        }
        if bleed.isEmpty {
            painted
        } else {
            painted.background(surface.fill ?? .clear, ignoresSafeAreaEdges: bleed)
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
