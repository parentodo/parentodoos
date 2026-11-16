import CoreGraphics
import Foundation

// MARK: - Felt tile recipe
//
// D-28 option C. A felt surface is rasterized once per recipe into a small 9-slice tile
// and stretched by SwiftUI. Everything here is integers and pure functions, so the cache
// key is the whole recipe and rasterizing off the main actor is safe.

struct FeltEdges: Sendable, Equatable {
    var top = 0
    var leading = 0
    var bottom = 0
    var trailing = 0
}

/// sRGB 8-bit color packed as 0xRRGGBBAA.
struct FeltRGBA: Hashable, Sendable {
    let packed: UInt32

    init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
        packed = UInt32(red) << 24 | UInt32(green) << 16 | UInt32(blue) << 8 | UInt32(alpha)
    }

    var red: CGFloat { CGFloat((packed >> 24) & 0xFF) / 255 }
    var green: CGFloat { CGFloat((packed >> 16) & 0xFF) / 255 }
    var blue: CGFloat { CGFloat((packed >> 8) & 0xFF) / 255 }
    var alpha: CGFloat { CGFloat(packed & 0xFF) / 255 }

    func cgColor(alphaScale: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha * alphaScale)
    }
}

/// Figma drop shadow in device pixels. `blurPx` is the Figma blur as written, never halved.
struct FeltShadowKey: Hashable, Sendable {
    let color: FeltRGBA
    let xPx: Int
    let yPx: Int
    let blurPx: Int
    let spreadPx: Int

    /// How far the shadow reaches past the felt on each side, in pixels.
    var reach: FeltEdges {
        let base = max(blurPx + spreadPx, 0)
        return FeltEdges(top: max(base - yPx, 0), leading: max(base - xPx, 0),
                         bottom: max(base + yPx, 0), trailing: max(base + xPx, 0))
    }

    var maxReach: Int {
        let r = reach
        return max(r.top, r.leading, r.bottom, r.trailing)
    }
}

/// Corner radii in device pixels, by physical corner. Layout direction is resolved before the key is built.
struct FeltCornerRadii: Hashable, Sendable {
    var topLeft: Int
    var topRight: Int
    var bottomRight: Int
    var bottomLeft: Int

    init(topLeft: Int, topRight: Int, bottomRight: Int, bottomLeft: Int) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    init(uniform radius: Int) {
        self.init(topLeft: radius, topRight: radius, bottomRight: radius, bottomLeft: radius)
    }

    var isUniform: Bool { topLeft == topRight && topRight == bottomRight && bottomRight == bottomLeft }

    /// Larger corner on each edge, which sets that edge's cap.
    var edgeMax: FeltEdges {
        FeltEdges(top: max(topLeft, topRight), leading: max(topLeft, bottomLeft),
                  bottom: max(bottomLeft, bottomRight), trailing: max(topRight, bottomRight))
    }
}

/// The whole rasterization recipe. A nil length means that axis is stretched by the 9-slice;
/// a value means the axis is short and is rasterized at its real length.
struct FeltTileKey: Hashable, Sendable {
    /// Length of the tiled middle strip, in points.
    static let middlePt = 48

    /// nil leaves the node interior untouched.
    let fill: FeltRGBA?
    let edge: FeltRGBA
    let radii: FeltCornerRadii
    let brush: FeltSurface.Brush
    let brushPx: Int
    let scale: Int
    let widthPx: Int?
    let heightPx: Int?
    let shadow: FeltShadowKey?

    /// Builds the key for a node of `nodeWidthPx` x `nodeHeightPx`, deciding per axis whether it is short.
    init(fill: FeltRGBA?, edge: FeltRGBA, radii: FeltCornerRadii, brush: FeltSurface.Brush = .oi, brushPx: Int,
         scale: Int, nodeWidthPx: Int, nodeHeightPx: Int, shadow: FeltShadowKey?) {
        self.fill = fill
        self.edge = edge
        self.radii = radii
        self.brush = brush
        self.brushPx = brushPx
        self.scale = scale
        self.shadow = shadow
        let caps = Self.caps(radii: radii, shadow: shadow)
        let middle = Self.middlePt * scale
        widthPx = nodeWidthPx <= caps.leading + caps.trailing + middle ? nodeWidthPx : nil
        heightPx = nodeHeightPx <= caps.top + caps.bottom + middle ? nodeHeightPx : nil
    }

    /// Per-edge cap: the larger corner on that edge, or the shadow reach when that is bigger.
    static func caps(radii: FeltCornerRadii, shadow: FeltShadowKey?) -> FeltEdges {
        let reach = shadow?.maxReach ?? 0
        let corners = radii.edgeMax
        return FeltEdges(top: max(corners.top, reach), leading: max(corners.leading, reach),
                         bottom: max(corners.bottom, reach), trailing: max(corners.trailing, reach))
    }
}

/// Everything the rasterizer and the view need, derived from the key.
struct FeltGeometry: Sendable {
    let scale: Int
    /// Where the felt stops being solid, in pixels past the node.
    let solidOutsetPx: Int
    /// Where the grain ends, in pixels past the node.
    let outsetPx: Int
    /// Transparent margin around the node in the tile, per edge.
    let overflow: FeltEdges
    /// 9-slice caps measured from the tile edge. Zero on a short axis.
    let capInsets: FeltEdges
    let nodeWidthPx: Int
    let nodeHeightPx: Int

    var tileWidthPx: Int { overflow.leading + nodeWidthPx + overflow.trailing }
    var tileHeightPx: Int { overflow.top + nodeHeightPx + overflow.bottom }

    init(_ key: FeltTileKey) {
        let profile = FeltBrushProfile.profile(for: key.brush)
        let brush = Double(key.brushPx)
        scale = key.scale
        solidOutsetPx = Int(brush * profile.solidFraction + 1e-9)
        outsetPx = Int((brush * profile.outerFraction).rounded(.up))
        let reach = key.shadow?.reach ?? FeltEdges()
        overflow = FeltEdges(top: max(outsetPx, reach.top), leading: max(outsetPx, reach.leading),
                             bottom: max(outsetPx, reach.bottom), trailing: max(outsetPx, reach.trailing))
        let cap = FeltTileKey.caps(radii: key.radii, shadow: key.shadow)
        let middle = FeltTileKey.middlePt * key.scale
        nodeWidthPx = key.widthPx ?? cap.leading + cap.trailing + middle
        nodeHeightPx = key.heightPx ?? cap.top + cap.bottom + middle
        let stretchesX = key.widthPx == nil
        let stretchesY = key.heightPx == nil
        capInsets = FeltEdges(
            top: stretchesY ? overflow.top + cap.top : 0, leading: stretchesX ? overflow.leading + cap.leading : 0,
            bottom: stretchesY ? overflow.bottom + cap.bottom : 0,
            trailing: stretchesX ? overflow.trailing + cap.trailing : 0
        )
    }

    /// CoreGraphics shadow blur for a Figma blur given in pixels.
    static func cgShadowBlur(figmaBlur: Int) -> CGFloat {
        CGFloat(figmaBlur) * shadowBlurCalibration
    }

    static let shadowBlurCalibration: CGFloat = 0.55

    /// Share of the grain outset the shadow envelope covers.
    static let shadowEnvelope: CGFloat = 0.8

    /// How much wider than the visible grain the felt body hides its own shadow.
    static let shadowGrainScale: CGFloat = 1.8

    /// A smooth ramp hides the shadow under the felt body, fully at the solid edge and gone at this share of the outset.
    static let shadowHiddenEdge: CGFloat = 0.85
    static let shadowHidingRings = 12
    static let shadowHidingStep: CGFloat = 0.15
}

/// A rasterized tile and the numbers SwiftUI needs to stretch it.
struct FeltTile: @unchecked Sendable {
    let image: CGImage
    let scale: Int
    let overflow: FeltEdges
    let capInsets: FeltEdges

    var byteCost: Int { image.bytesPerRow * image.height }
}
