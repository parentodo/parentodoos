import CoreGraphics
import Foundation

/// Reads a rendered CGImage the way tools/ds-measure/pxprobe reads reference PNGs. Coordinates are points.
struct FeltPixelProbe {
    let width: Int
    let height: Int
    let scale: Double
    private let data: [UInt8]

    init(_ image: CGImage, scale: Double) {
        let w = image.width, h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        buffer.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        width = w
        height = h
        self.scale = scale
        data = buffer
    }

    typealias RGB = (r: Int, g: Int, b: Int)

    func rgb(px x: Int, _ y: Int) -> RGB {
        let i = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
    }

    private func px(_ pt: Double) -> Int { Int((pt * scale).rounded(.down)) }

    static func distance(_ a: RGB, _ b: RGB) -> Int { max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)) }

    struct Box: Equatable {
        var x: Double, y: Double, width: Double, height: Double
    }

    /// Bounding box of pixels within `tol` (max channel difference) of `target` inside a point rect.
    func bbox(of target: RGB, tol: Int, in rect: CGRect) -> Box? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in px(rect.minY)..<px(rect.maxY) {
            for x in px(rect.minX)..<px(rect.maxX) where Self.distance(rgb(px: x, y), target) <= tol {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return Box(x: Double(minX) / scale, y: Double(minY) / scale,
                   width: Double(maxX - minX + 1) / scale, height: Double(maxY - minY + 1) / scale)
    }

    /// Rows below `nodeBottom` at column `x` that stay white (within 1 level) before the first shadow pixel.
    func whiteExtent(below nodeBottom: Double, column x: Double) -> Double {
        var y = px(nodeBottom)
        while y < height, Self.distance(rgb(px: px(x), y), (255, 255, 255)) <= 1 { y += 1 }
        return Double(y) / scale - nodeBottom
    }

    /// The darkest shade below `nodeBottom` at column `x` and the run of rows within 2 levels of it, in points below the node.
    func darkestBand(below nodeBottom: Double, column x: Double, span: Double) -> (level: Int, start: Double, end: Double) {
        let first = px(nodeBottom), last = min(px(nodeBottom + span), height - 1)
        let gray = { (y: Int) -> Int in let c = rgb(px: px(x), y); return (c.r + c.g + c.b) / 3 }
        let level = (first...last).map(gray).min()!
        let rows = (first...last).filter { gray($0) <= level + 2 }
        return (level, Double(rows.first!) / scale - nodeBottom, Double(rows.last! + 1) / scale - nodeBottom)
    }

    /// Largest and smallest gray along a row segment, to check a straight edge band has no periodic dip.
    func grayRange(row y: Double, from x0: Double, to x1: Double) -> (min: Int, max: Int) {
        let values = (px(x0)..<px(x1)).map { x -> Int in let c = rgb(px: x, px(y)); return (c.r + c.g + c.b) / 3 }
        return (values.min()!, values.max()!)
    }

    /// Distinct levels, share of the two most common levels, and the median gray in a one-point strip.
    func stripStats(y: Double, from x0: Double, width: Double) -> (levels: Int, topTwoShare: Double, median: Int) {
        var counts: [Int: Int] = [:]
        for row in px(y)..<px(y + 1) {
            for x in px(x0)..<px(x0 + width) {
                let c = rgb(px: x, row)
                counts[(c.r + c.g + c.b) / 3, default: 0] += 1
            }
        }
        let total = counts.values.reduce(0, +)
        var running = 0
        var median = 0
        for level in counts.keys.sorted() {
            running += counts[level] ?? 0
            if running * 2 >= total { median = level; break }
        }
        let topTwo = counts.values.sorted(by: >).prefix(2).reduce(0, +)
        return (counts.count, Double(topTwo) / Double(total), median)
    }
}
