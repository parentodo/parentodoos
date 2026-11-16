import CoreGraphics
import Foundation
import os
import SwiftUI
import Testing
@testable import Parentodo

private let pink = FeltRGBA(red: 0xFF, green: 0xAA, blue: 0xAA, alpha: 0xFF)
private let white = FeltRGBA(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 0xFF)
private let cardShadow = FeltShadowKey(color: FeltRGBA(red: 0x4B, green: 0x4B, blue: 0x4B, alpha: 0x29),
                                       xPx: 0, yPx: 8, blurPx: 40, spreadPx: 0)

private func key(fill: FeltRGBA? = pink, radius: Int, brush: Int, scale: Int = 2, width: Int, height: Int,
                 shadow: FeltShadowKey? = nil) -> FeltTileKey {
    FeltTileKey(fill: fill, edge: fill ?? pink, radii: FeltCornerRadii(uniform: radius), brushPx: brush, scale: scale,
                nodeWidthPx: width, nodeHeightPx: height, shadow: shadow)
}

@Suite("Felt tile geometry and key (D-28)")
struct FeltTileGeometryTests {
    @Test("a capsule stretches its width and keeps its real height")
    func capsuleIsShortOnHeight() {
        let k = key(radius: 52, brush: 36, width: 307, height: 104)
        #expect(k.widthPx == nil)
        #expect(k.heightPx == 104)
    }

    @Test("a card no taller than its two shadow caps keeps its height; a taller one is sliced on both axes")
    func shadowWidensTheShortLimit() {
        let short = key(fill: white, radius: 32, brush: 38, width: 682, height: 96, shadow: cardShadow)
        #expect(short.heightPx == 96)
        let cropped = key(fill: white, radius: 32, brush: 38, width: 682, height: 98, shadow: cardShadow)
        #expect(cropped.heightPx == nil)
        let tall = key(fill: white, radius: 56, brush: 42, width: 654, height: 280, shadow: cardShadow)
        #expect(tall.widthPx == nil && tall.heightPx == nil)
    }

    @Test("a circle is its caps on both axes; a toggle slices its width")
    func smallShapesAreShortEverywhere() {
        let toggle = key(radius: 24, brush: 24, width: 96, height: 48)
        #expect(toggle.widthPx == nil && toggle.heightPx == 48)
        let circle = key(radius: 32, brush: 24, width: 64, height: 64)
        #expect(circle.widthPx == 64 && circle.heightPx == 64)
    }

    @Test("every recipe field changes the key")
    func keysDiffer() {
        let base = key(radius: 52, brush: 36, width: 307, height: 104)
        let variants = [
            key(fill: white, radius: 52, brush: 36, width: 307, height: 104),
            key(radius: 40, brush: 36, width: 307, height: 104),
            key(radius: 52, brush: 30, width: 307, height: 104),
            key(radius: 52, brush: 36, scale: 3, width: 307, height: 104),
            key(radius: 52, brush: 36, width: 307, height: 96),
            key(radius: 52, brush: 36, width: 307, height: 104, shadow: cardShadow),
        ]
        #expect(Set(variants + [base]).count == variants.count + 1)
    }

    @Test("stretched widths share one key, so cards of different widths share a tile")
    func widthDoesNotSplitTheKey() {
        #expect(key(radius: 52, brush: 36, width: 307, height: 104) == key(radius: 52, brush: 36, width: 640, height: 104))
    }

    @Test("tile pixel size matches the geometry and caps never cross")
    func geometryMatchesRaster() {
        let k = key(fill: white, radius: 32, brush: 38, width: 682, height: 96, shadow: cardShadow)
        let geometry = FeltGeometry(k)
        let tile = FeltRasterizer.rasterize(k)
        #expect(tile.image.width == geometry.tileWidthPx)
        #expect(tile.image.height == geometry.tileHeightPx)
        #expect(geometry.capInsets.top == 0 && geometry.capInsets.bottom == 0)
        #expect(geometry.capInsets.leading + geometry.capInsets.trailing < geometry.tileWidthPx)
        #expect(geometry.overflow.bottom >= 48)
    }

    @Test("grain opacity falls monotonically from solid to the outer limit")
    func grainOpacityFades() {
        let samples = stride(from: 0.0, through: 1.0, by: 0.1).map { FeltBrushProfile.profile(for: .oi).grainOpacity(atDepth: $0) }
        #expect(samples.first == 1 && samples.last == 0)
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 })
    }

    @Test("resolved SwiftUI colors pack to sRGB 8-bit")
    func colorPacking() {
        let resolved = Color(red: 1, green: 0xAA / 255, blue: 0xAA / 255).resolve(in: EnvironmentValues())
        #expect(FeltRGBA(resolved) == pink)
    }

    @Test("the same recipe rasterizes to the same pixels")
    func rasterizerIsDeterministic() throws {
        let k = key(radius: 52, brush: 36, width: 307, height: 104)
        let first = try #require(FeltRasterizer.rasterize(k).image.dataProvider?.data)
        let second = try #require(FeltRasterizer.rasterize(k).image.dataProvider?.data)
        #expect(first as Data == second as Data)
    }

    @Test("tiles rasterized at the same time match one rasterized alone")
    func concurrentRasterizationMatchesSerial() throws {
        let k = key(fill: white, radius: 48, brush: 38, width: 686, height: 140, shadow: cardShadow)
        let alone = try #require(FeltRasterizer.rasterize(k).image.dataProvider?.data) as Data
        let tiles = OSAllocatedUnfairLock(initialState: [Data?]())
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            let data = FeltRasterizer.rasterize(k).image.dataProvider?.data as Data?
            tiles.withLock { $0.append(data) }
        }
        let matching = tiles.withLock { $0.filter { $0 == alone }.count }
        #expect(matching == 16)
    }
}
