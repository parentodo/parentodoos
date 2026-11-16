import CoreGraphics
import Foundation

// MARK: - Rasterizer
//
// Pure function key -> tile. CoreGraphics only, so it runs on any thread.

enum FeltRasterizer {
    /// Everything the drawing steps share, in points.
    private struct Plan {
        let node: CGRect
        let radius: CGFloat
        let solid: CGFloat
        let outset: CGFloat
        let canvasWidth: CGFloat
        let fill: FeltRGBA
    }

    private struct Dot {
        let rect: CGRect
        let opacity: CGFloat
    }

    static func rasterize(_ key: FeltTileKey) -> FeltTile {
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
            radius: CGFloat(key.radiusPx) / scale,
            solid: CGFloat(geometry.solidOutsetPx) / scale,
            outset: CGFloat(geometry.outsetPx) / scale,
            canvasWidth: CGFloat(width) / scale,
            fill: key.fill
        )
        var rng = SplitMix64(state: seed(of: key))
        if let shadow = key.shadow {
            drawShadow(shadow, plan: plan, context: context)
        }
        drawFelt(plan: plan, dots: grainDots(plan: plan, rng: &rng), context: context)
        guard let image = context.makeImage() else {
            preconditionFailure("felt tile bitmap could not be snapshotted")
        }
        return FeltTile(image: image, scale: key.scale, overflow: geometry.overflow, capInsets: geometry.capInsets)
    }

    private static func corePath(plan: Plan, grow: CGFloat) -> CGPath {
        let rect = plan.node.insetBy(dx: -grow, dy: -grow)
        let r = min(max(plan.radius + grow, 0), rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    private static func drawFelt(plan: Plan, dots: [Dot], context: CGContext) {
        context.setFillColor(plan.fill.cgColor())
        context.addPath(corePath(plan: plan, grow: plan.solid))
        context.fillPath()
        for dot in dots {
            context.setFillColor(plan.fill.cgColor(alphaScale: dot.opacity))
            context.fillEllipse(in: dot.rect)
        }
    }

    /// Draws only the shadow of the felt envelope (node grown toward the grain limit, plus spread), then lets the
    /// felt body hide it near the node. The envelope lands off the canvas so the felt drawn afterwards is not
    /// composited twice.
    private static func drawShadow(_ shadow: FeltShadowKey, plan: Plan, context: CGContext) {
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
        let envelope = plan.outset * FeltGeometry.shadowEnvelope + CGFloat(shadow.spreadPx) / scale
        context.addPath(corePath(plan: plan, grow: envelope))
        context.fillPath()
        context.restoreGState()

        let hiddenEdge = plan.outset * FeltGeometry.shadowOcclusion
        let rings = FeltGeometry.shadowOcclusionRings
        context.setBlendMode(.destinationOut)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: FeltGeometry.shadowOcclusionStep))
        for ring in 0..<rings {
            let t = CGFloat(ring) / CGFloat(rings - 1)
            context.addPath(corePath(plan: plan, grow: plan.solid + (hiddenEdge - plan.solid) * t))
            context.fillPath()
        }
        context.setBlendMode(.normal)
    }

    /// Seeded dots scattered outward from the solid core, thinning and fading with depth.
    private static func grainDots(plan: Plan, rng: inout SplitMix64) -> [Dot] {
        let grain = plan.outset - plan.solid
        guard grain > 0 else { return [] }
        let core = plan.node.insetBy(dx: -plan.solid, dy: -plan.solid)
        let coreRadius = min(plan.radius + plan.solid, core.width / 2, core.height / 2)
        var dots: [Dot] = []
        for (point, normal) in perimeter(of: core, radius: coreRadius, step: 0.35) {
            for _ in 0..<4 {
                let depth = pow(rng.next(), FeltGeometry.grainDepthBias) * grain
                let fraction = depth / grain
                guard rng.next() < pow(1 - fraction, FeltGeometry.grainDensityFalloff) else { continue }
                let along = (rng.next() - 0.5) * 0.7
                let size = 0.2 + rng.next() * 0.3
                let center = CGPoint(x: point.x + normal.dx * depth - normal.dy * along,
                                     y: point.y + normal.dy * depth + normal.dx * along)
                dots.append(Dot(
                    rect: CGRect(x: center.x - size, y: center.y - size, width: size * 2, height: size * 2),
                    opacity: CGFloat(FeltGeometry.grainOpacity(atDepth: Double(fraction)))
                ))
            }
        }
        return dots
    }

    private static func perimeter(of rect: CGRect, radius r: CGFloat, step: CGFloat) -> [(CGPoint, CGVector)] {
        var points: [(CGPoint, CGVector)] = []
        func line(_ from: CGPoint, _ to: CGPoint, _ normal: CGVector) {
            let length = hypot(to.x - from.x, to.y - from.y)
            guard length > 0 else { return }
            for i in 0..<Int(length / step) {
                let t = CGFloat(i) * step / length
                points.append((CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), normal))
            }
        }
        func arc(_ center: CGPoint, _ start: CGFloat) {
            let count = max(Int(r * .pi / 2 / step), 1)
            for i in 0..<count {
                let a = start + CGFloat(i) / CGFloat(count) * .pi / 2
                let n = CGVector(dx: cos(a), dy: sin(a))
                points.append((CGPoint(x: center.x + n.dx * r, y: center.y + n.dy * r), n))
            }
        }
        line(CGPoint(x: rect.minX + r, y: rect.minY), CGPoint(x: rect.maxX - r, y: rect.minY), CGVector(dx: 0, dy: -1))
        arc(CGPoint(x: rect.maxX - r, y: rect.minY + r), -.pi / 2)
        line(CGPoint(x: rect.maxX, y: rect.minY + r), CGPoint(x: rect.maxX, y: rect.maxY - r), CGVector(dx: 1, dy: 0))
        arc(CGPoint(x: rect.maxX - r, y: rect.maxY - r), 0)
        line(CGPoint(x: rect.maxX - r, y: rect.maxY), CGPoint(x: rect.minX + r, y: rect.maxY), CGVector(dx: 0, dy: 1))
        arc(CGPoint(x: rect.minX + r, y: rect.maxY - r), .pi / 2)
        line(CGPoint(x: rect.minX, y: rect.maxY - r), CGPoint(x: rect.minX, y: rect.minY + r), CGVector(dx: -1, dy: 0))
        arc(CGPoint(x: rect.minX + r, y: rect.minY + r), .pi)
        return points
    }

    /// FNV-1a over every field of the key, so the same recipe always scatters the same dots.
    private static func seed(of key: FeltTileKey) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ value: Int) {
            var v = UInt64(bitPattern: Int64(value))
            for _ in 0..<8 {
                hash = (hash ^ (v & 0xFF)) &* 0x0000_0100_0000_01B3
                v >>= 8
            }
        }
        mix(Int(key.fill.packed))
        mix(key.radiusPx)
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
