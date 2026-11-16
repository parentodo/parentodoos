import CoreGraphics
import Foundation
import os

// MARK: - Rasterizer
//
// Pure function key -> tile. Callable from any thread, one tile at a time.

enum FeltRasterizer {
    /// Everything the drawing steps share, in points.
    private struct Plan {
        let node: CGRect
        let radii: FeltRadii
        let solid: CGFloat
        let outset: CGFloat
        let canvasWidth: CGFloat
        let fill: FeltRGBA?
        let edge: FeltRGBA
        let profile: FeltBrushProfile

        /// The node shape grown (or shrunk, when negative) by `amount` on every side.
        func path(grow amount: CGFloat) -> CGPath {
            FeltOutline.path(node.insetBy(dx: -amount, dy: -amount), radii.grown(by: amount))
        }
    }

    private struct Dot {
        let rect: CGRect
        let opacity: CGFloat
    }

    /// CoreGraphics drew different pixels for one key when tiles rasterized concurrently (a shadowed
    /// card matched its serial tile in 1 of 16), so tiles draw one at a time.
    private static let drawing = OSAllocatedUnfairLock()

    static func rasterize(_ key: FeltTileKey) -> FeltTile {
        drawing.withLock { draw(key) }
    }

    private static func draw(_ key: FeltTileKey) -> FeltTile {
        let geometry = FeltGeometry(key)
        let width = geometry.tileWidthPx
        let height = geometry.tileHeightPx
        let scale = CGFloat(key.scale)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            preconditionFailure("felt tile \(width)x\(height)px does not fit a bitmap context")
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.scaleBy(x: scale, y: scale)

        let plan = Plan(
            node: CGRect(x: CGFloat(geometry.overflow.leading) / scale, y: CGFloat(geometry.overflow.top) / scale,
                         width: CGFloat(geometry.nodeWidthPx) / scale, height: CGFloat(geometry.nodeHeightPx) / scale),
            radii: FeltRadii(topLeft: CGFloat(key.radii.topLeft) / scale, topRight: CGFloat(key.radii.topRight) / scale,
                         bottomRight: CGFloat(key.radii.bottomRight) / scale,
                         bottomLeft: CGFloat(key.radii.bottomLeft) / scale),
            solid: CGFloat(geometry.solidOutsetPx) / scale,
            outset: CGFloat(geometry.outsetPx) / scale,
            canvasWidth: CGFloat(width) / scale,
            fill: key.fill,
            edge: key.edge,
            profile: FeltBrushProfile.profile(for: key.brush)
        )
        var rng = SplitMix64(state: seed(of: key))
        let dots = grainDots(plan: plan, rng: &rng)
        if let shadow = key.shadow {
            let grain = (plan.outset - plan.solid) * FeltGeometry.shadowGrainScale
            let hiding = scatter(plan: plan, grow: plan.solid, direction: 1, grain: grain, rng: &rng)
            drawShadow(shadow, plan: plan, hiding: hiding, context: context)
        }
        drawFelt(plan: plan, dots: dots, context: context)
        guard let image = context.makeImage() else {
            preconditionFailure("felt tile bitmap could not be snapshotted")
        }
        return FeltTile(image: image, scale: key.scale, overflow: geometry.overflow, capInsets: geometry.capInsets)
    }

    /// Fill the node exactly, then the edge ring centered on the node edge: solid from -solid to +solid, grain beyond.
    private static func drawFelt(plan: Plan, dots: [Dot], context: CGContext) {
        if let fill = plan.fill {
            context.setFillColor(fill.cgColor())
            context.addPath(plan.path(grow: 0))
            context.fillPath()
        }
        context.setFillColor(plan.edge.cgColor())
        context.addPath(plan.path(grow: plan.solid))
        context.addPath(plan.path(grow: -plan.solid))
        context.fillPath(using: .evenOdd)
        for dot in dots {
            context.setFillColor(plan.edge.cgColor(alphaScale: dot.opacity))
            context.fillEllipse(in: dot.rect)
        }
    }

    /// Draws only the shadow, cast from the felt envelope (node plus ring grown toward the grain limit, plus spread)
    /// and hidden wherever felt sits, so a wider scatter than the visible grain punches speckles into it. The envelope lands off the
    /// canvas so the felt drawn afterwards is not composited twice. With no fill, only the ring casts it.
    private static func drawShadow(_ shadow: FeltShadowKey, plan: Plan, hiding: [Dot], context: CGContext) {
        let scale = context.ctm.a
        let park = plan.canvasWidth + 1
        context.saveGState()
        // setShadow ignores the CTM, so the offset is in device pixels and the base y axis points up.
        context.setShadow(
            offset: CGSize(width: CGFloat(shadow.xPx) - park * scale, height: -CGFloat(shadow.yPx)),
            blur: FeltGeometry.cgShadowBlur(figmaBlur: shadow.blurPx),
            color: shadow.color.cgColor()
        )
        context.translateBy(x: park, y: 0)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.addPath(plan.path(grow: plan.outset * FeltGeometry.shadowEnvelope + CGFloat(shadow.spreadPx) / scale))
        if plan.fill == nil {
            context.addPath(plan.path(grow: -plan.solid))
        }
        context.fillPath(using: .evenOdd)
        context.restoreGState()

        context.setBlendMode(.destinationOut)
        let hiddenEdge = plan.outset * FeltGeometry.shadowHiddenEdge
        let rings = FeltGeometry.shadowHidingRings
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: FeltGeometry.shadowHidingStep))
        for ring in 0..<rings {
            let t = CGFloat(ring) / CGFloat(rings - 1)
            context.addPath(plan.path(grow: plan.solid + (hiddenEdge - plan.solid) * t))
            context.fillPath()
        }
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.addPath(plan.path(grow: plan.solid))
        context.fillPath()
        for dot in hiding {
            context.fillEllipse(in: dot.rect)
        }
        context.setBlendMode(.normal)
    }

    /// Seeded dots scattered across the grain on both sides of the ring, thinning and fading with depth. The
    /// outer pass draws first so a filled surface keeps its calibrated look; inner grain only shows when the
    /// fill differs from the edge.
    private static func grainDots(plan: Plan, rng: inout SplitMix64) -> [Dot] {
        let grain = plan.outset - plan.solid
        guard grain > 0 else { return [] }
        var dots = scatter(plan: plan, grow: plan.solid, direction: 1, grain: grain, rng: &rng)
        if plan.fill != plan.edge {
            dots += scatter(plan: plan, grow: -plan.solid, direction: -1, grain: grain, rng: &rng)
        }
        return dots
    }

    private static func scatter(plan: Plan, grow: CGFloat, direction: CGFloat, grain: CGFloat,
                                rng: inout SplitMix64) -> [Dot] {
        let profile = plan.profile
        let boundary = plan.node.insetBy(dx: -grow, dy: -grow)
        var dots: [Dot] = []
        let outline = FeltOutline.perimeter(of: boundary, radii: plan.radii.grown(by: grow), step: profile.stepPt)
        for (point, outward) in outline {
            let normal = CGVector(dx: outward.dx * direction, dy: outward.dy * direction)
            for _ in 0..<profile.candidatesPerStep {
                let depth = pow(rng.next(), profile.depthExponent) * grain
                let fraction = depth / grain
                guard rng.next() < pow(1 - fraction, profile.keepExponent) else { continue }
                let along = (rng.next() - 0.5) * profile.angularJitter
                let range = profile.dotRadiusRange
                let size = range.lowerBound + rng.next() * (range.upperBound - range.lowerBound)
                let center = CGPoint(x: point.x + normal.dx * depth - normal.dy * along,
                                     y: point.y + normal.dy * depth + normal.dx * along)
                dots.append(Dot(
                    rect: CGRect(x: center.x - size, y: center.y - size, width: size * 2, height: size * 2),
                    opacity: CGFloat(profile.grainOpacity(atDepth: fraction))
                ))
            }
        }
        return dots
    }

    /// FNV-1a over the key. A filled even-cornered Oi surface hashes exactly the fields it had before the
    /// edge, corner and brush dimensions existed, so its calibrated scatter stays put.
    private static func seed(of key: FeltTileKey) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ value: Int) {
            var v = UInt64(bitPattern: Int64(value))
            for _ in 0..<8 {
                hash = (hash ^ (v & 0xFF)) &* 0x0000_0100_0000_01B3
                v >>= 8
            }
        }
        mix(Int(key.edge.packed))
        mix(key.radii.topLeft)
        mix(key.brushPx)
        mix(key.scale)
        mix(key.widthPx ?? -1)
        mix(key.heightPx ?? -1)
        if let shadow = key.shadow {
            mix(Int(shadow.color.packed))
            mix(shadow.xPx)
            mix(shadow.yPx)
            mix(shadow.blurPx)
            mix(shadow.spreadPx)
        } else {
            mix(-1)
        }
        if !key.radii.isUniform {
            [key.radii.topRight, key.radii.bottomRight, key.radii.bottomLeft].forEach(mix)
        }
        if key.fill != key.edge {
            mix(key.fill.map { Int($0.packed) } ?? -2)
        }
        if let index = FeltSurface.Brush.allCases.firstIndex(of: key.brush), index > 0 {
            mix(index)
        }
        return hash
    }
}

struct SplitMix64 {
    var state: UInt64

    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double(z ^ (z >> 31)) / Double(UInt64.max)
    }
}
