// Stacks pt-space crops of several PNGs into one 2x column, for side-by-side review.
// usage: compose <out.png> <png>[@x,y,w,h] ...
// Each source's scale follows pxprobe's rule: 750px wide or "@2x" in the name is 2x, else 1x.
// Without a crop the whole image is used. A 6pt grey gap separates the rows.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func load(_ path: String) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("cannot read \(path)") }
    return image
}

func scale(of path: String, width: Int) -> CGFloat {
    path.contains("@2x") || width == 750 ? 2 : 1
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else { print("usage: compose <out.png> <png>[@x,y,w,h] ..."); exit(2) }

var rows: [(CGImage, CGRect)] = []
for spec in args.dropFirst() {
    var path = spec
    var cropPt: [CGFloat]? = nil
    if let at = spec.lastIndex(of: "@") {
        let numbers = spec[spec.index(after: at)...].split(separator: ",").compactMap { Double($0) }.map { CGFloat($0) }
        if numbers.count == 4 {
            cropPt = numbers
            path = String(spec[..<at])
        }
    }
    let image = load(path)
    let s = scale(of: path, width: image.width)
    let crop = cropPt.map { CGRect(x: $0[0] * s, y: $0[1] * s, width: $0[2] * s, height: $0[3] * s) }
        ?? CGRect(x: 0, y: 0, width: image.width, height: image.height)
    guard let cropped = image.cropping(to: crop) else { fatalError("bad crop \(spec)") }
    rows.append((cropped, CGRect(x: 0, y: 0, width: crop.width * 2 / s, height: crop.height * 2 / s)))
}

let gap: CGFloat = 12
let width = rows.map(\.1.width).max()!
let height = rows.map(\.1.height).reduce(0, +) + gap * CGFloat(rows.count - 1)
let ctx = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(CGColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1))
ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
ctx.interpolationQuality = .none
var top: CGFloat = 0
for (image, rect) in rows {
    ctx.draw(image, in: CGRect(x: 0, y: height - top - rect.height, width: rect.width, height: rect.height))
    top += rect.height + gap
}
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[0]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
print("wrote \(args[0]) \(Int(width))x\(Int(height))")
