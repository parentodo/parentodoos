// replay-pin: b1d4cff1efdb
import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Shared renderer and PNG exporter for design-system render tests. It hosts a view in a
// UIHostingController at @3x with ja_JP, light style and the default text size, measures its
// layout size, and writes PNGs under $DS_CAPTURE_OUT (pass it to xcodebuild as
// TEST_RUNNER_DS_CAPTURE_OUT). Without the variable nothing is written.

enum DSCapture {
    /// The width of the test device. The height is left open: offered 844, a column taller
    /// than the screen reports a squeezed size and its wrapped texts truncate.
    static let proposal = CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)
    /// Blank band around the layout box, so overflow outside the node (shadow, felt) is kept. The
    /// widest is `shadow.contentCard`, which reaches 32.8pt below its card.
    static let margin: CGFloat = 36
    static let scale: CGFloat = 3
    private static let bandHeight: CGFloat = 2000
    /// Layout sizes are compared within two device pixels. SwiftUI rounds a text's own height
    /// up to a pixel and the hosting view rounds the total up again, so a 25.6pt line measures
    /// up to 2/3pt more.
    static let layoutTolerance: CGFloat = 2 / scale

    struct Rendered {
        let image: UIImage
        /// Size the view takes when offered `proposal`. `image` is this plus `margin` on each side.
        let layoutSize: CGSize

        var pixels: DSPixels? { DSPixels(image) }
    }

    @MainActor
    static func render<V: View>(_ view: V, felt: DSFelt = .on) -> Rendered {
        let pinned = view
            .dsFelt(felt)
            // A snapshot is one pass, so a tile that is not cached yet is rasterized during layout.
            .feltRasterization(.inline)
            .environment(\.locale, Locale(identifier: "ja_JP"))
            .environment(\.dynamicTypeSize, .large)
            .environment(\.colorScheme, .light)
        let layoutSize = host(pinned).sizeThatFits(in: proposal)
        let canvas = CGSize(width: layoutSize.width + margin * 2, height: layoutSize.height + margin * 2)
        let framed = pinned
            .frame(width: layoutSize.width, height: layoutSize.height)
            .frame(width: canvas.width, height: canvas.height)
            .background(DSColor.surfacePage)
        let controller = host(framed)
        // The hosting view sits in a container so the window can be shorter than the canvas (see below).
        let container = UIViewController()
        container.addChild(controller)
        container.view.addSubview(controller.view)
        controller.didMove(toParent: container)
        controller.view.frame = CGRect(origin: .zero, size: canvas)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: canvas)
        window.traitOverrides.userInterfaceStyle = .light
        window.traitOverrides.accessibilityContrast = .normal
        window.traitOverrides.preferredContentSizeCategory = .large
        window.rootViewController = container
        window.isHidden = false
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.preferredRange = .standard
        // The render server draws the snapshot. `CALayer.render(in:)` drops the far cap of a tiled
        // 9-slice image, which is how every felt surface is drawn. The render server refuses a window
        // much over 8000 pixels tall and leaves the image empty, so a tall canvas is drawn in bands.
        var drawn = true
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            for top in stride(from: 0, to: canvas.height, by: bandHeight) {
                let band = CGRect(x: 0, y: 0, width: canvas.width, height: min(bandHeight, canvas.height - top))
                window.frame = band
                controller.view.frame = CGRect(x: 0, y: -top, width: canvas.width, height: canvas.height)
                context.cgContext.saveGState()
                context.cgContext.translateBy(x: 0, y: top)
                context.cgContext.clip(to: band)
                drawn = window.drawHierarchy(in: band, afterScreenUpdates: true) && drawn
                context.cgContext.restoreGState()
            }
        }
        if !drawn { Issue.record("the render server did not draw the snapshot") }
        window.isHidden = true
        return Rendered(image: image, layoutSize: layoutSize)
    }

    /// Writes `<DS_CAPTURE_OUT>/<name>.png`. `name` may contain subdirectories.
    static func export(_ rendered: Rendered, as name: String) throws {
        let data = try #require(rendered.image.pngData(), "\(name) encodes as PNG")
        guard let root = ProcessInfo.processInfo.environment["DS_CAPTURE_OUT"], !root.isEmpty else { return }
        let file = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("\(name).png")
        // replay-path: none (the folder of a PNG it writes under DS_CAPTURE_OUT; it reads nothing)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    @MainActor
    private static func host<V: View>(_ view: V) -> UIHostingController<V> {
        let controller = UIHostingController(rootView: view)
        // The device safe area would shift the content away from the canvas origin.
        controller.safeAreaRegions = []
        return controller
    }
}

/// An sRGB color at 8 bits per channel.
struct DSRGB: Equatable, CustomStringConvertible {
    let red: Int
    let green: Int
    let blue: Int

    init(red: Int, green: Int, blue: Int) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(hex: Int) {
        self.init(red: (hex >> 16) & 0xFF, green: (hex >> 8) & 0xFF, blue: hex & 0xFF)
    }

    /// The token as drawn in light style at normal contrast.
    init(_ color: Color) {
        let traits = UITraitCollection { mutable in
            mutable.userInterfaceStyle = .light
            mutable.accessibilityContrast = .normal
        }
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        UIColor(color).resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(red: Int((red * 255).rounded()), green: Int((green * 255).rounded()), blue: Int((blue * 255).rounded()))
    }

    var luminance: Int { red * 299 + green * 587 + blue * 114 }
    var description: String { String(format: "#%02X%02X%02X", red, green, blue) }

    func isClose(to other: DSRGB, tolerance: Int = 3) -> Bool {
        abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance
            && abs(blue - other.blue) <= tolerance
    }
}

/// Decoded pixels of a rendered image, addressed in the layout box's point coordinates.
struct DSPixels {
    private let bytes: [UInt8]
    private let width: Int
    private let height: Int

    init?(_ image: UIImage) {
        guard let cgImage = image.cgImage else { return nil }
        let (columns, rows) = (cgImage.width, cgImage.height)
        var buffer = [UInt8](repeating: 0, count: columns * rows * 4)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            return true
        }
        guard drawn else { return nil }
        bytes = buffer
        width = columns
        height = rows
    }

    private func color(offset: Int) -> DSRGB {
        DSRGB(red: Int(bytes[offset]), green: Int(bytes[offset + 1]), blue: Int(bytes[offset + 2]))
    }

    /// The pixel at a point of the layout box (origin at its top-leading corner).
    func color(at point: CGPoint) -> DSRGB {
        let column = Int(((point.x + DSCapture.margin) * DSCapture.scale).rounded(.down))
        let row = Int(((point.y + DSCapture.margin) * DSCapture.scale).rounded(.down))
        return color(offset: (min(max(row, 0), height - 1) * width + min(max(column, 0), width - 1)) * 4)
    }

    /// The darkest pixel: the core of a glyph stroke when the image holds dark text.
    var darkest: DSRGB {
        var result = DSRGB(hex: 0xFFFFFF)
        for offset in stride(from: 0, to: bytes.count, by: 4) where color(offset: offset).luminance < result.luminance {
            result = color(offset: offset)
        }
        return result
    }

    /// Whether anything but the page ground was drawn.
    func hasInk(on ground: DSRGB) -> Bool {
        stride(from: 0, to: bytes.count, by: 4).contains { !color(offset: $0).isClose(to: ground) }
    }

    func isIdentical(to other: DSPixels) -> Bool { bytes == other.bytes }
}
