import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// How DS surfaces get their felt in the app: tiles come from the prewarmed cache, and a tile that is
// missing is rasterized off the main thread while the surface shows its plain look.

@Suite("Felt adoption (D-28)", .serialized)
@MainActor
struct FeltAdoptionTests {
    @Test("after prewarming, the whole catalog draws from the cache")
    func prewarmCoversTheCatalog() async {
        let environment = EnvironmentValues()
        let keys = FeltPrewarm.keys(displayScale: DSCapture.scale, in: environment)
        // Its own cache: other render tests fill and evict the shared one in parallel.
        let cache = FeltTileCache()
        await FeltPrewarm.rasterize(keys, into: cache)
        let evicted = keys.filter { !cache.cachedKeys.contains($0) }.count
        #expect(evicted == 0, "every prewarm tile fits in the cache together")

        // No suspension point from here to the last statistics read, so no other test's misses are counted.
        let before = cache.statistics
        let specimens = DSCatalog.all
        for specimen in specimens {
            _ = DSCapture.render(specimen.make().environment(\.feltTileCache, cache), felt: .on)
        }
        let after = cache.statistics
        let unlisted = cache.cachedKeys.subtracting(keys)
        #expect(after.misses == before.misses, "tiles the prewarm list lacks: \(unlisted)")
        #expect(after.hits > before.hits, "the catalog drew felt")
        let costs = keys.map { key -> (bytes: Int, key: FeltTileKey) in
            let geometry = FeltGeometry(key)
            return (geometry.tileWidthPx * geometry.tileHeightPx * 4, key)
        }
        let prewarmBytes = costs.map(\.bytes).reduce(0, +)
        #expect(prewarmBytes < FeltTileCache.defaultByteLimit * 3 / 4, "the prewarm list leaves room for a screen's own tiles")
        print("FELT_PREWARM_BYTES total=\(prewarmBytes)")
        for cost in costs.sorted(by: { $0.bytes > $1.bytes }).prefix(14) {
            let geometry = FeltGeometry(cost.key)
            print("FELT_PREWARM_TILE bytes=\(cost.bytes) px=\(geometry.tileWidthPx)x\(geometry.tileHeightPx) " +
                  "radius=\(cost.key.radii.topLeft) brush=\(cost.key.brushPx) shadow=\(cost.key.shadow != nil) " +
                  "exact=\(cost.key.widthPx != nil)/\(cost.key.heightPx != nil)")
        }
        print("FELT_PREWARM specimens=\(specimens.count) prewarm_keys=\(keys.count) entries=\(after.entries) " +
              "bytes=\(after.bytes) limit=\(FeltTileCache.defaultByteLimit) catalog_misses=\(after.misses - before.misses) " +
              "catalog_hits=\(after.hits - before.hits)")
    }

    @Test("a missing tile shows the plain surface, is rasterized off the main thread, then the felt replaces it")
    func deferredMiss() async throws {
        // Its own cache, so the tile is missing and no other test's main-thread misses are counted.
        let surface = DSSurface.capsule(fill: Color(red: 0.31, green: 0.62, blue: 0.93), feltWidth: 18)
        let size = CGSize(width: 120, height: 40)
        let key = try #require(surface.felt).tileKey(size: size, scale: 3, in: EnvironmentValues())
        let cache = FeltTileCache()
        #expect(cache.cached(key) == nil)
        let mainThreadMisses = cache.statistics.mainThreadMisses

        let node = Color.clear.frame(width: size.width, height: size.height).dsSurface(surface)
            .padding(DSCapture.margin).background(Color.white).environment(\.displayScale, DSCapture.scale)
            .environment(\.feltTileCache, cache)
        let host = UIHostingController(rootView: node)
        host.safeAreaRegions = []
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: size.width + DSCapture.margin * 2,
                              height: size.height + DSCapture.margin * 2)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()

        let first = try snapshot(window)
        let blue = DSRGB(red: 79, green: 158, blue: 237)
        let above = CGPoint(x: 60, y: -2)
        #expect(first.color(at: CGPoint(x: 60, y: 20)).isClose(to: blue), "the plain fill is there at once")
        #expect(first.color(at: above).isClose(to: DSRGB(hex: 0xFFFFFF)), "no felt on the first pass")

        var felted = first
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while !felted.color(at: above).isClose(to: blue), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            felted = try snapshot(window)
        }
        #expect(felted.color(at: above).isClose(to: blue), "the felt replaced the plain surface")
        #expect(cache.cached(key) != nil)
        #expect(cache.statistics.mainThreadMisses == mainThreadMisses, "the miss was not rasterized on the main thread")
    }

    private func snapshot(_ window: UIWindow) throws -> DSPixels {
        let format = UIGraphicsImageRendererFormat()
        format.scale = DSCapture.scale
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try #require(DSPixels(image))
    }
}
