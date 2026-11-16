import SwiftUI
import Testing
import UIKit
@testable import Parentodo

@Suite("Felt surface fill, edge, corners and brush renders (D-28)")
@MainActor
struct FeltSurfaceVariantRenderTests {
    private func image<V: View>(_ view: V) throws -> UIImage {
        let renderer = ImageRenderer(content: view.environment(\.displayScale, 2).feltRasterization(.inline))
        renderer.scale = 2
        return try #require(renderer.uiImage, "scene rendered")
    }

    private func probe<V: View>(_ view: V) throws -> FeltPixelProbe {
        FeltPixelProbe(try #require(try image(view).cgImage), scale: 2)
    }

    private func page(_ color: Color, width: CGFloat = 375, height: CGFloat = 120,
                      @ViewBuilder _ node: () -> some View) -> some View {
        node().frame(width: width, height: height).background(color)
    }

    @Test("an outline input row keeps its interior and shows an edge ring past the node")
    func outlineRow() throws {
        let row = FeltSurface(fill: .white, edge: Color(white: 0xF7 / 255.0), shape: .rounded(20), brushWidth: 4)
        let scene = page(.white) { Color.clear.frame(width: 327, height: 52).feltSurface(row) }
        let render = try probe(scene)
        let center = render.rgb(px: 375, 120)
        #expect(FeltPixelProbe.distance(center, (255, 255, 255)) == 0, "interior stays white")
        let ring = try #require(render.bbox(of: (0xF7, 0xF7, 0xF7), tol: 2, in: CGRect(x: 0, y: 0, width: 375, height: 120)))
        print("FELT_OUTLINE ring bbox w=\(ring.width) h=\(ring.height) pastNodeEachSide=\((ring.width - 327) / 2)")
        #expect(ring.width >= 327 && ring.width <= 327 + 2 * 3)
    }

    @Test("a clear fill leaves the background inside the ring")
    func clearFillRing() throws {
        let background = Color(red: 0.2, green: 0.4, blue: 0.6)
        let avatar = FeltSurface(fill: nil, edge: .white, shape: .capsule, brushWidth: 3, brush: .witchHouse)
        let render = try probe(page(background, width: 80, height: 80) {
            Color.clear.frame(width: 32, height: 32).feltSurface(avatar)
        })
        let center = render.rgb(px: 80, 80)
        #expect(FeltPixelProbe.distance(center, (51, 102, 153)) <= 1, "interior shows the background")
        let ring = render.bbox(of: (255, 255, 255), tol: 40, in: CGRect(x: 0, y: 0, width: 80, height: 80))
        #expect((ring?.width ?? 0) >= 32, "the ring is drawn")
    }

    @Test("a segment with uneven radii rounds its leading corners and squares its trailing ones")
    func unevenSegment() throws {
        let radii = RectangleCornerRadii(topLeading: 20, bottomLeading: 20, bottomTrailing: 0, topTrailing: 0)
        let segment = FeltSurface(color: FeltScenes.pink, shape: .uneven(radii), brushWidth: 3)
        let scene = page(.white, width: 160, height: 100) { Color.clear.frame(width: 81.75, height: 52).feltSurface(segment) }
        let render = try probe(scene)
        let left = 160 / 2 - 81.75 / 2, right = left + 81.75, top = 24.0, bottom = 76.0
        let page = (255, 255, 255)
        #expect(FeltPixelProbe.distance(render.rgb(px: Int((left + 1) * 2), Int((top + 1) * 2)), page) <= 4)
        #expect(FeltPixelProbe.distance(render.rgb(px: Int((left + 1) * 2), Int((bottom - 2) * 2)), page) <= 4)
        #expect(FeltPixelProbe.distance(render.rgb(px: Int((right - 2) * 2), Int((top + 1) * 2)), (0xFF, 0xAA, 0xAA)) <= 2)
        #expect(FeltPixelProbe.distance(render.rgb(px: Int((right - 2) * 2), Int((bottom - 2) * 2)), (0xFF, 0xAA, 0xAA)) <= 2)
    }

    @Test("each brush renders its own deterministic scatter")
    func brushesDifferAndRepeat() throws {
        func capsule(_ brush: FeltSurface.Brush) -> some View {
            page(.white) {
                Color.clear.frame(width: 153.5, height: 52)
                    .feltSurface(FeltSurface(color: FeltScenes.pink, shape: .capsule, brushWidth: 18, brush: brush))
            }
        }
        let renders = try FeltSurface.Brush.allCases.map { try #require(image(capsule($0)).pngData()) }
        let again = try FeltSurface.Brush.allCases.map { try #require(image(capsule($0)).pngData()) }
        #expect(renders == again, "same recipe, same bytes")
        #expect(Set(renders).count == renders.count, "brushes differ from each other")
    }

    @Test("exports the variant sheet for review")
    func exportsSheet() throws {
        let path = ProcessInfo.processInfo.environment["FELT_OUT"] ?? NSTemporaryDirectory() + "felt-renders"
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try #require(image(FeltScenes.variants).pngData())
        try data.write(to: directory.appendingPathComponent("variants@2x.png"))
        print("FELT_OUT_DIR \(directory.path)")
    }
}
