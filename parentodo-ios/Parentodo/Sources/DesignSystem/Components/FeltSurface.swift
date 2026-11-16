import SwiftUI

// MARK: - FeltSurface
//
// D-28 option C. Figma draws surfaces with a scatter brush, so the edge is woolly and the
// shadow follows it. `.feltSurface(_:)` paints that edge behind a view without changing its
// layout size or hit area. The felt is rasterized once per recipe (see FeltTile.swift) and
// stretched as a 9-slice, so scrolling costs an image draw, not a blur.
//
// A tile that is not cached yet is rasterized off the main thread, and the surface shows a flat
// placeholder until then (see `FeltRasterization`).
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

/// When a felt tile that is not cached yet gets rasterized.
public enum FeltRasterization: Sendable {
    /// Off the main thread. The surface shows its placeholder until the tile is ready.
    case deferred
    /// During layout, on the main thread. For snapshots, which never wait for a second pass.
    case inline
}

extension EnvironmentValues {
    @Entry var feltRasterization: FeltRasterization = .deferred
    /// The app always uses the shared cache; a test that reads cache counters passes its own.
    @Entry var feltTileCache: FeltTileCache = .shared
}

public extension View {
    /// Paints the felt edge behind this view. Layout size and hit area stay the view's own.
    func feltSurface(_ surface: FeltSurface) -> some View {
        background {
            FeltBackdrop(surface: surface) { FeltPlaceholder(surface: surface) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    func feltRasterization(_ rasterization: FeltRasterization) -> some View {
        environment(\.feltRasterization, rasterization)
    }
}

/// The flat fill a bare `.feltSurface` shows while its tile is rasterized.
private struct FeltPlaceholder: View {
    let surface: FeltSurface

    var body: some View {
        if let fill = surface.fill {
            switch surface.shape {
            case .capsule: Capsule().fill(fill)
            case let .rounded(radius): RoundedRectangle(cornerRadius: radius).fill(fill)
            case let .uneven(radii): UnevenRoundedRectangle(cornerRadii: radii).fill(fill)
            }
        }
    }
}

struct FeltBackdrop<Placeholder: View>: View {
    let surface: FeltSurface
    @ViewBuilder let placeholder: Placeholder

    @Environment(\.self) private var environment
    @Environment(\.displayScale) private var displayScale
    @Environment(\.feltRasterization) private var rasterization
    @Environment(\.feltTileCache) private var cache
    @State private var loaded: (key: FeltTileKey, tile: FeltTile)?

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width > 0, proxy.size.height > 0 {
                let key = surface.tileKey(size: proxy.size, scale: displayScale, in: environment)
                if let tile = tile(for: key) {
                    tileImage(for: tile)
                } else {
                    // The rectangle carries the task: an empty placeholder would never start it.
                    Rectangle().fill(.clear).overlay { placeholder }.task(id: key) {
                        FeltPrewarm.start(displayScale: displayScale, in: environment)
                        loaded = (key, await cache.rasterized(key))
                    }
                }
            }
        }
    }

    private func tile(for key: FeltTileKey) -> FeltTile? {
        if let loaded, loaded.key == key { return loaded.tile }
        if let cached = cache.cached(key) { return cached }
        return rasterization == .inline ? cache.tile(for: key) : nil
    }

    /// A node shorter than the tile crops the middle strip; a longer one repeats it.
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
}

extension FeltSurface {
    /// The recipe at `size` points. Leading and trailing corners resolve to left and right here.
    func tileKey(size: CGSize, scale displayScale: CGFloat, in environment: EnvironmentValues) -> FeltTileKey {
        let scale = max(Int(displayScale.rounded()), 1)
        let s = CGFloat(scale)
        let widthPx = Int((size.width * s).rounded())
        let heightPx = Int((size.height * s).rounded())
        return FeltTileKey(
            fill: fill.map { FeltRGBA($0.resolve(in: environment)) },
            edge: FeltRGBA(edge.resolve(in: environment)),
            radii: Self.radii(shape, widthPx: widthPx, heightPx: heightPx, scale: s,
                              rightToLeft: environment.layoutDirection == .rightToLeft),
            brush: brush, brushPx: Int((brushWidth * s).rounded()), scale: scale,
            nodeWidthPx: widthPx, nodeHeightPx: heightPx,
            shadow: shadow.map { shadow in
                FeltShadowKey(color: FeltRGBA(shadow.color.resolve(in: environment)),
                              xPx: Int((shadow.x * s).rounded()), yPx: Int((shadow.y * s).rounded()),
                              blurPx: Int((shadow.blur * s).rounded()), spreadPx: Int((shadow.spread * s).rounded()))
            }
        )
    }

    /// Each corner is clamped to half the short side.
    private static func radii(_ shape: Shape, widthPx: Int, heightPx: Int, scale: CGFloat,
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
