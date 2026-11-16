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

/// The whole rasterization recipe. A nil length means that axis is stretched by the 9-slice;
/// a value means the axis is short and is rasterized at its real length.
struct FeltTileKey: Hashable, Sendable {
    /// Length of the tiled middle strip, in points.
    static let middlePt = 48

    let fill: FeltRGBA
    let radiusPx: Int
    let brushPx: Int
    let scale: Int
    let widthPx: Int?
    let heightPx: Int?
    let shadow: FeltShadowKey?

    /// Builds the key for a node of `nodeWidthPx` x `nodeHeightPx`, deciding per axis whether it is short.
    init(fill: FeltRGBA, radiusPx: Int, brushPx: Int, scale: Int,
         nodeWidthPx: Int, nodeHeightPx: Int, shadow: FeltShadowKey?) {
        self.fill = fill
        self.radiusPx = radiusPx
        self.brushPx = brushPx
        self.scale = scale
        self.shadow = shadow
        let cap = max(radiusPx, shadow?.maxReach ?? 0)
        let shortLimit = 2 * cap + Self.middlePt * scale
        widthPx = nodeWidthPx <= shortLimit ? nodeWidthPx : nil
        heightPx = nodeHeightPx <= shortLimit ? nodeHeightPx : nil
    }
}

/// Everything the rasterizer and the view need, derived from the key.
struct FeltGeometry: Sendable {
    let scale: Int
    let radiusPx: Int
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
        scale = key.scale
        radiusPx = key.radiusPx
        solidOutsetPx = key.brushPx / 6
        outsetPx = (key.brushPx + 1) / 2
        let reach = key.shadow?.reach ?? FeltEdges()
        overflow = FeltEdges(top: max(outsetPx, reach.top), leading: max(outsetPx, reach.leading),
                             bottom: max(outsetPx, reach.bottom), trailing: max(outsetPx, reach.trailing))
        let cap = max(key.radiusPx, key.shadow?.maxReach ?? 0)
        let middle = FeltTileKey.middlePt * key.scale
        nodeWidthPx = key.widthPx ?? 2 * cap + middle
        nodeHeightPx = key.heightPx ?? 2 * cap + middle
        let stretchesX = key.widthPx == nil
        let stretchesY = key.heightPx == nil
        capInsets = FeltEdges(
            top: stretchesY ? overflow.top + cap : 0, leading: stretchesX ? overflow.leading + cap : 0,
            bottom: stretchesY ? overflow.bottom + cap : 0, trailing: stretchesX ? overflow.trailing + cap : 0
        )
    }

    /// Opacity of a grain dot at `fraction` (0 at the solid edge, 1 at the outer limit).
    static func grainOpacity(atDepth fraction: Double) -> Double {
        let t = min(max(fraction, 0), 1)
        return pow(1 - t, grainFalloff)
    }

    static let grainFalloff = 0.9
    static let grainDensityFalloff = 1.0
    static let grainDepthBias = 1.5

    /// CoreGraphics shadow blur for a Figma blur given in pixels.
    static func cgShadowBlur(figmaBlur: Int) -> CGFloat {
        CGFloat(figmaBlur) * shadowBlurCalibration
    }

    static let shadowBlurCalibration: CGFloat = 0.5

    /// Share of the grain outset the shadow envelope covers.
    static let shadowEnvelope: CGFloat = 0.85

    /// The felt body hides its own shadow, fully inside the solid core and fading out by this share of the grain outset.
    static let shadowOcclusion: CGFloat = 0.9
    static let shadowOcclusionRings = 12
    static let shadowOcclusionStep: CGFloat = 0.25
}

/// A rasterized tile and the numbers SwiftUI needs to stretch it.
struct FeltTile: @unchecked Sendable {
    let image: CGImage
    let scale: Int
    let overflow: FeltEdges
    let capInsets: FeltEdges

    var byteCost: Int { image.bytesPerRow * image.height }
}
