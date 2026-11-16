// Pixel probe for docs/figma-screenshot reference PNGs.
// Coordinates are in pt; the scale (px per pt) comes from the image width:
// 750px-wide exports are 2x, a file name containing "@2x" is 2x, everything else 1x.
//
// Usage:
//   pxprobe info  <png>
//   pxprobe color <png> <x> <y>                      hex at a pt coordinate
//   pxprobe hist  <png> <x> <y> <w> <h> [top]        most frequent colors in a pt rect
//   pxprobe hrun  <png> <y> <x0> <x1> [tol]          runs of near-equal color along a row
//   pxprobe vrun  <png> <x> <y0> <y1> [tol]          runs of near-equal color along a column
//   pxprobe bbox  <png> <hex> <tol> <x> <y> <w> <h>  bounding box of matching pixels in a pt rect
//   pxprobe inkbox <png> <bg-hex> <tol> <x> <y> <w> <h> bounding box of pixels farther than tol from bg
//   pxprobe diff  <png> <png> [step] [tol]           share of pt-grid samples that differ (staleness check)
import CoreGraphics
import Foundation
import ImageIO

struct Bitmap {
    let width: Int
    let height: Int
    let scale: Double
    let data: [UInt8]

    init(path: String) {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            fatalError("cannot read \(path)")
        }
        let w = image.width, h = image.height
        width = w
        height = h
        scale = Bitmap.scale(forPixelWidth: w, name: (path as NSString).lastPathComponent)
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        buffer.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        data = buffer
    }

    static func scale(forPixelWidth width: Int, name: String) -> Double {
        if name.contains("@2x") { return 2 }
        if let forced = ProcessInfo.processInfo.environment["PXPROBE_SCALE"], let value = Double(forced) {
            return value
        }
        return width == 750 ? 2 : 1
    }

    func rgb(px x: Int, _ y: Int) -> (Int, Int, Int) {
        let cx = min(max(x, 0), width - 1)
        let cy = min(max(y, 0), height - 1)
        let i = (cy * width + cx) * 4
        return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
    }

    func px(_ pt: Double) -> Int { Int((pt * scale).rounded(.down)) }
    func pt(_ px: Int) -> Double { Double(px) / scale }
}

func hex(_ c: (Int, Int, Int)) -> String { String(format: "#%02X%02X%02X", c.0, c.1, c.2) }

func parseHex(_ s: String) -> (Int, Int, Int) {
    let v = Int(s.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16)!
    return ((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF)
}

func distance(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Int {
    max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2))
}

func fmt(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: pxprobe <info|color|hist|hrun|vrun|bbox> <png> ...")
    exit(2)
}
let bmp = Bitmap(path: args[2])
let num = { (i: Int) -> Double in Double(args[i])! }

switch args[1] {
case "info":
    print("\(bmp.width)x\(bmp.height)px scale=\(fmt(bmp.scale)) -> \(fmt(bmp.pt(bmp.width)))x\(fmt(bmp.pt(bmp.height)))pt")
case "color":
    print(hex(bmp.rgb(px: bmp.px(num(3)), bmp.px(num(4)))))
case "hist":
    let x0 = bmp.px(num(3)), y0 = bmp.px(num(4))
    let x1 = bmp.px(num(3) + num(5)), y1 = bmp.px(num(4) + num(6))
    let top = args.count > 7 ? Int(args[7])! : 6
    var counts: [String: Int] = [:]
    for y in y0..<y1 { for x in x0..<x1 { counts[hex(bmp.rgb(px: x, y)), default: 0] += 1 } }
    let total = max((x1 - x0) * (y1 - y0), 1)
    for (key, n) in counts.sorted(by: { $0.value > $1.value }).prefix(top) {
        print("\(key) \(String(format: "%.1f", Double(n) * 100 / Double(total)))%")
    }
case "hrun", "vrun":
    let horizontal = args[1] == "hrun"
    let fixed = bmp.px(num(3)), a = bmp.px(num(4)), b = bmp.px(num(5))
    let tol = args.count > 6 ? Int(args[6])! : 3
    let minRun = Int(ProcessInfo.processInfo.environment["PXPROBE_MINRUN"] ?? "2")!
    var start = a
    var color = horizontal ? bmp.rgb(px: a, fixed) : bmp.rgb(px: fixed, a)
    var i = a + 1
    while i <= b {
        let c = i == b ? (-999, -999, -999) : (horizontal ? bmp.rgb(px: i, fixed) : bmp.rgb(px: fixed, i))
        if distance(c, color) > tol {
            if i - start >= minRun {
                print("\(fmt(bmp.pt(start)))..\(fmt(bmp.pt(i)))pt len=\(fmt(bmp.pt(i - start))) \(hex(color))")
            }
            start = i
            color = c
        }
        i += 1
    }
case "bbox", "inkbox":
    let target = parseHex(args[3])
    let tol = Int(args[4])!
    let invert = args[1] == "inkbox"
    let x0 = bmp.px(num(5)), y0 = bmp.px(num(6))
    let x1 = bmp.px(num(5) + num(7)), y1 = bmp.px(num(6) + num(8))
    var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1, n = 0
    for y in y0..<y1 {
        for x in x0..<x1 where (distance(bmp.rgb(px: x, y), target) <= tol) != invert {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y); n += 1
        }
    }
    if n == 0 { print("none"); break }
    print("x=\(fmt(bmp.pt(minX))) y=\(fmt(bmp.pt(minY))) w=\(fmt(bmp.pt(maxX - minX + 1))) h=\(fmt(bmp.pt(maxY - minY + 1))) px=\(n)")
case "diff":
    let other = Bitmap(path: args[3])
    let step = args.count > 4 ? Double(args[4])! : 2
    let tol = args.count > 5 ? Int(args[5])! : 24
    let wPt = min(bmp.pt(bmp.width), other.pt(other.width))
    let hPt = min(bmp.pt(bmp.height), other.pt(other.height))
    var total = 0, changed = 0
    var minX = Double.infinity, minY = Double.infinity, maxX = -1.0, maxY = -1.0
    var y = 0.0
    while y < hPt {
        var x = 0.0
        while x < wPt {
            total += 1
            if distance(bmp.rgb(px: bmp.px(x), bmp.px(y)), other.rgb(px: other.px(x), other.px(y))) > tol {
                changed += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
            x += step
        }
        y += step
    }
    let share = String(format: "%.2f", Double(changed) * 100 / Double(max(total, 1)))
    print(changed == 0 ? "same (\(total) samples)" :
        "changed=\(share)% bbox x=\(fmt(minX))..\(fmt(maxX)) y=\(fmt(minY))..\(fmt(maxY))pt (\(total) samples)")
default:
    print("unknown command \(args[1])")
    exit(2)
}
