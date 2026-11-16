import SwiftUI

// MARK: - FeltSurface
//
// D-28 option C. Figma draws surfaces with a scatter brush, so the edge is woolly and the
// shadow follows it. `.feltSurface(_:)` paints that edge behind a view without changing its
// layout size or hit area. The felt is rasterized once per recipe (see FeltTile.swift) and
// stretched as a 9-slice, so scrolling costs an image draw, not a blur.
//
// The caller passes Figma values as written (brush width, shadow blur, signed y).
// Ancestors that clip, such as List rows or ScrollView, cut the overflow; give them insets.

public struct FeltShadow: Equatable, Sendable {
    public var color: Color
    public var x: CGFloat
    public var y: CGFloat
    public var blur: CGFloat
    public var spread: CGFloat

    public init(color: Color, x: CGFloat = 0, y: CGFloat, blur: CGFloat, spread: CGFloat = 0) {
        self.color = color
        self.x = x
        self.y = y
        self.blur = blur
        self.spread = spread
    }
}

public struct FeltSurface: Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        case capsule
        case rounded(CGFloat)
        /// Leading and trailing corners follow the layout direction.
        case uneven(RectangleCornerRadii)
    }

    /// The Figma scatter brushes (design-system-spec §2). Only `oi` is calibrated against PNGs.
    public enum Brush: Equatable, Sendable, CaseIterable {
        case oi
        case witchHouse
        case shoegaze
    }

    /// nil leaves the node interior untouched.
    public var fill: Color?
    public var edge: Color
    public var shape: Shape
    public var brush: Brush
    public var brushWidth: CGFloat
    public var shadow: FeltShadow?

    /// Filled surface: the edge has the fill color.
    public init(color: Color, shape: Shape, brushWidth: CGFloat, brush: Brush = .oi, shadow: FeltShadow? = nil) {
        self.init(fill: color, edge: color, shape: shape, brushWidth: brushWidth, brush: brush, shadow: shadow)
    }

    /// Outline or two-tone surface.
    public init(fill: Color?, edge: Color, shape: Shape, brushWidth: CGFloat, brush: Brush = .oi,
                shadow: FeltShadow? = nil) {
        self.fill = fill
        self.edge = edge
        self.shape = shape
        self.brush = brush
        self.brushWidth = brushWidth
        self.shadow = shadow
    }
}

public extension View {
    /// Paints the felt edge behind this view. Layout size and hit area stay the view's own.
    func feltSurface(_ surface: FeltSurface) -> some View {
        background { FeltBackdrop(surface: surface).allowsHitTesting(false).accessibilityHidden(true) }
            .contentShape(Rectangle())
    }
}

struct FeltBackdrop: View {
    let surface: FeltSurface

    @Environment(\.self) private var environment
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width > 0, proxy.size.height > 0 {
                tileImage(for: FeltTileCache.shared.tile(for: Self.key(surface, size: proxy.size,
                                                                      scale: displayScale, in: environment)))
            }
        }
    }

    private func tileImage(for tile: FeltTile) -> some View {
        let scale = CGFloat(tile.scale)
        let caps = tile.capInsets
        let overflow = tile.overflow
        return Image(decorative: tile.image, scale: scale)
            .resizable(
                capInsets: EdgeInsets(top: CGFloat(caps.top) / scale, leading: CGFloat(caps.leading) / scale,
                                      bottom: CGFloat(caps.bottom) / scale, trailing: CGFloat(caps.trailing) / scale),
                resizingMode: .tile
            )
            .padding(EdgeInsets(
                top: -CGFloat(overflow.top) / scale, leading: -CGFloat(overflow.leading) / scale,
                bottom: -CGFloat(overflow.bottom) / scale, trailing: -CGFloat(overflow.trailing) / scale
            ))
    }

    /// The recipe for `surface` at `size` points. Leading and trailing corners resolve to left and right here.
    static func key(_ surface: FeltSurface, size: CGSize, scale displayScale: CGFloat,
                    in environment: EnvironmentValues) -> FeltTileKey {
        let scale = max(Int(displayScale.rounded()), 1)
        let s = CGFloat(scale)
        let widthPx = Int((size.width * s).rounded())
        let heightPx = Int((size.height * s).rounded())
        return FeltTileKey(
            fill: surface.fill.map { FeltRGBA($0.resolve(in: environment)) },
            edge: FeltRGBA(surface.edge.resolve(in: environment)),
            radii: radii(surface.shape, widthPx: widthPx, heightPx: heightPx, scale: s,
                         rightToLeft: environment.layoutDirection == .rightToLeft),
            brush: surface.brush, brushPx: Int((surface.brushWidth * s).rounded()), scale: scale,
            nodeWidthPx: widthPx, nodeHeightPx: heightPx,
            shadow: surface.shadow.map { shadow in
                FeltShadowKey(color: FeltRGBA(shadow.color.resolve(in: environment)),
                              xPx: Int((shadow.x * s).rounded()), yPx: Int((shadow.y * s).rounded()),
                              blurPx: Int((shadow.blur * s).rounded()), spreadPx: Int((shadow.spread * s).rounded()))
            }
        )
    }

    /// Each corner is clamped to half the short side.
    private static func radii(_ shape: FeltSurface.Shape, widthPx: Int, heightPx: Int, scale: CGFloat,
                              rightToLeft: Bool) -> FeltCornerRadii {
        let limit = min(widthPx, heightPx) / 2
        func px(_ value: CGFloat) -> Int { min(max(Int((value * scale).rounded()), 0), limit) }
        switch shape {
        case .capsule:
            return FeltCornerRadii(uniform: limit)
        case let .rounded(radius):
            return FeltCornerRadii(uniform: px(radius))
        case let .uneven(corners):
            let leading = (top: px(corners.topLeading), bottom: px(corners.bottomLeading))
            let trailing = (top: px(corners.topTrailing), bottom: px(corners.bottomTrailing))
            let (left, right) = rightToLeft ? (trailing, leading) : (leading, trailing)
            return FeltCornerRadii(topLeft: left.top, topRight: right.top, bottomRight: right.bottom,
                                   bottomLeft: left.bottom)
        }
    }
}

extension FeltRGBA {
    init(_ resolved: Color.Resolved) {
        func byte(_ value: Float) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        self.init(red: byte(resolved.red), green: byte(resolved.green), blue: byte(resolved.blue),
                  alpha: byte(resolved.opacity))
    }
}
