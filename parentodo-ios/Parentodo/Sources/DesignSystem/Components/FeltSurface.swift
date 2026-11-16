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
    }

    public var color: Color
    public var shape: Shape
    public var brushWidth: CGFloat
    public var shadow: FeltShadow?

    public init(color: Color, shape: Shape, brushWidth: CGFloat, shadow: FeltShadow? = nil) {
        self.color = color
        self.shape = shape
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
                tileImage(for: FeltTileCache.shared.tile(for: key(for: proxy.size)))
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

    private func key(for size: CGSize) -> FeltTileKey {
        let scale = max(Int(displayScale.rounded()), 1)
        let s = CGFloat(scale)
        let widthPx = Int((size.width * s).rounded())
        let heightPx = Int((size.height * s).rounded())
        let radiusPx: Int
        switch surface.shape {
        case .capsule: radiusPx = min(widthPx, heightPx) / 2
        case let .rounded(radius): radiusPx = min(Int((radius * s).rounded()), widthPx / 2, heightPx / 2)
        }
        return FeltTileKey(
            fill: FeltRGBA(surface.color.resolve(in: environment)),
            radiusPx: radiusPx, brushPx: Int((surface.brushWidth * s).rounded()), scale: scale,
            nodeWidthPx: widthPx, nodeHeightPx: heightPx,
            shadow: surface.shadow.map { shadow in
                FeltShadowKey(color: FeltRGBA(shadow.color.resolve(in: environment)),
                              xPx: Int((shadow.x * s).rounded()), yPx: Int((shadow.y * s).rounded()),
                              blurPx: Int((shadow.blur * s).rounded()), spreadPx: Int((shadow.spread * s).rounded()))
            }
        )
    }
}

extension FeltRGBA {
    init(_ resolved: Color.Resolved) {
        func byte(_ value: Float) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
        self.init(red: byte(resolved.red), green: byte(resolved.green), blue: byte(resolved.blue),
                  alpha: byte(resolved.opacity))
    }
}
