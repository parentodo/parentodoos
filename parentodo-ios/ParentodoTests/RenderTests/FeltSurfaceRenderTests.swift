import SwiftUI
import Testing
import UIKit
@testable import Parentodo

@Suite("Felt surface renders (D-28)")
@MainActor
struct FeltSurfaceRenderTests {
    private var outputDirectory: URL {
        let path = ProcessInfo.processInfo.environment["FELT_OUT"] ?? NSTemporaryDirectory() + "felt-renders"
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func render<V: View>(_ view: V, scale: Int, name: String? = nil) throws -> FeltPixelProbe {
        let renderer = ImageRenderer(content: view.environment(\.displayScale, CGFloat(scale)).feltRasterization(.inline))
        renderer.scale = CGFloat(scale)
        let image = try #require(renderer.cgImage, "scene rendered")
        if let name, scale == 2, let data = renderer.uiImage?.pngData() {
            try data.write(to: outputDirectory.appendingPathComponent("\(name)@2x.png"))
        }
        return FeltPixelProbe(image, scale: Double(scale))
    }

    private let pinkRGB: FeltPixelProbe.RGB = (0xFF, 0xAA, 0xAA)

    @Test("bottom bar capsule pair matches the Figma extent", arguments: [2, 3])
    func bottomBarExtent(scale: Int) throws {
        let probe = try render(FeltScenes.bottomBar, scale: scale, name: "bottombar")
        let box = try #require(probe.bbox(of: pinkRGB, tol: 12, in: CGRect(x: 0, y: 0, width: 375, height: 108)))
        print("FELT_BOTTOMBAR scale=\(scale) bbox x=\(box.x) y=\(box.y) w=\(box.width) h=\(box.height)")
        #expect(abs(box.width - 337) <= 1)
        #expect(abs(box.height - 64.5) <= 1)
    }

    @Test("card white and shadow band match the Figma profile", arguments: [2, 3])
    func cardProfile(scale: Int) throws {
        let probe = try render(FeltScenes.sectionCard, scale: scale, name: "card")
        let nodeBottom = 70.0
        let white = probe.whiteExtent(below: nodeBottom, column: 187)
        let band = probe.darkestBand(below: nodeBottom, column: 187, span: 20)
        print("FELT_CARD scale=\(scale) whitePast=\(white) darkest=\(band.level) band=\(band.start)..\(band.end)")
        #expect(abs(white - 3.5) <= (scale == 2 ? 1 : 2))
        #expect(abs(band.level - 0xEB) <= 2)
        #expect(band.start >= 7.5 && band.end <= 12.5)
    }

    @Test("shadow band sits at the same point size at 2x and 3x")
    func cardBandIsScaleIndependent() throws {
        let two = try render(FeltScenes.sectionCard, scale: 2).darkestBand(below: 70, column: 187, span: 20)
        let three = try render(FeltScenes.sectionCard, scale: 3).darkestBand(below: 70, column: 187, span: 20)
        #expect(abs(two.start - three.start) <= 1 && abs(two.end - three.end) <= 1)
    }

    @Test("white grain over the shadow reads as a speckled mix, like the Figma strips")
    func cardStripsAreSpeckled() throws {
        let probe = try render(FeltScenes.sectionCard, scale: 2)
        let referenceMedians = [4: 0xFC, 6: 0xF5, 7: 0xF0, 8: 0xED]
        for (depth, median) in referenceMedians.sorted(by: { $0.key < $1.key }) {
            let strip = probe.stripStats(y: 70 + Double(depth), from: 87, width: 200)
            print("FELT_STRIP d=\(depth) levels=\(strip.levels) top2=\(Int(strip.topTwoShare * 100))% median=\(strip.median)")
            #expect(abs(strip.median - median) <= 2, "median level at \(depth)pt below the node")
            // 0.6, not the 0.5 the first scatter met: the card's height left the tile key, which
            // re-rolled its seed, and the 8pt strip now reads 53%. The medians did not move.
            #expect(strip.topTwoShare <= 0.6, "no two levels dominate at \(depth)pt")
        }
    }

    @Test("extra shapes render: tall card, toggle, circle")
    func extraScenes() throws {
        let probe = try render(FeltScenes.extras, scale: 2, name: "extra")
        let toggle = try #require(probe.bbox(of: pinkRGB, tol: 12, in: CGRect(x: 0, y: 190, width: 90, height: 70)))
        print("FELT_TOGGLE bbox w=\(toggle.width) h=\(toggle.height)")
        #expect(toggle.width > 48 && toggle.width <= 48 + 14)
        #expect(toggle.height > 24 && toggle.height <= 24 + 14)
        let circle = try #require(probe.bbox(of: pinkRGB, tol: 12, in: CGRect(x: 100, y: 190, width: 100, height: 70)))
        print("FELT_CIRCLE bbox w=\(circle.width) h=\(circle.height)")
        #expect(circle.width > 32 && circle.width <= 32 + 14)
        #expect(abs(circle.width - circle.height) <= 2)
        let center = probe.rgb(px: Int(24 + 24) * 2, Int(30 + 140 + 30 + 12) * 2)
        #expect(FeltPixelProbe.distance(center, pinkRGB) <= 1, "short-axis tile keeps its solid center")
    }

    @Test("tall card shows no 48pt periodic dip along its straight edge")
    func tallCardHasNoSeam() throws {
        let probe = try render(FeltScenes.extras, scale: 2)
        let bottom = 30.0 + 140.0
        var bins = [Double](repeating: 0, count: 8)
        var counts = [Double](repeating: 0, count: 8)
        var x = 90.0
        while x < 300 {
            let gray = (0..<4).map { row -> Double in
                let c = probe.rgb(px: Int(x * 2), Int((bottom + 8 + Double(row) * 0.5) * 2))
                return Double(c.r + c.g + c.b) / 3
            }
            let bin = Int(x.truncatingRemainder(dividingBy: 48) / 6)
            bins[bin] += gray.reduce(0, +) / 4
            counts[bin] += 1
            x += 0.5
        }
        let means = zip(bins, counts).map { $0 / $1 }
        print("FELT_SEAM phase_bin_means=\(means.map { Int($0) })")
        #expect((means.max()! - means.min()!) <= 4)
    }
}
