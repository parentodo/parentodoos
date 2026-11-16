import CoreGraphics
import Foundation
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

@Suite("Felt tile cache (D-28)")
struct FeltTileCacheTests {
    private let base = key(radius: 52, brush: 36, width: 307, height: 104)

    @Test("a hit returns the same image instance and rasterizes once")
    func hitSharesTheImage() {
        let cache = FeltTileCache()
        let first = cache.tile(for: base)
        let second = cache.tile(for: base)
        #expect(first.image === second.image)
        #expect(cache.statistics.misses == 1 && cache.statistics.hits == 1)
    }

    @Test("distinct recipes get distinct entries")
    func distinctKeys() {
        let cache = FeltTileCache()
        _ = cache.tile(for: base)
        _ = cache.tile(for: key(fill: white, radius: 52, brush: 36, width: 307, height: 104))
        _ = cache.tile(for: key(radius: 40, brush: 36, width: 307, height: 104))
        _ = cache.tile(for: key(radius: 52, brush: 30, width: 307, height: 104))
        _ = cache.tile(for: key(radius: 52, brush: 36, width: 307, height: 96))
        #expect(cache.statistics.entries == 5)
    }

    @Test("eviction keeps the total under the byte limit and drops the least recently used")
    func evictsLeastRecentlyUsed() {
        let one = FeltRasterizer.rasterize(base).byteCost
        let cache = FeltTileCache(byteLimit: one * 2 + one / 2)
        let a = base
        let b = key(radius: 52, brush: 30, width: 307, height: 104)
        let c = key(radius: 52, brush: 24, width: 307, height: 104)
        _ = cache.tile(for: a)
        _ = cache.tile(for: b)
        _ = cache.tile(for: a)
        _ = cache.tile(for: c)
        let stats = cache.statistics
        #expect(stats.bytes <= one * 2 + one / 2)
        #expect(stats.entries == 2)
        let before = cache.statistics.misses
        _ = cache.tile(for: a)
        #expect(cache.statistics.misses == before, "a was used last before c, so it survived")
        _ = cache.tile(for: b)
        #expect(cache.statistics.misses == before + 1, "b was the least recently used, so it was evicted")
    }

    @Test("many threads asking for the same recipes get the identical images")
    func concurrentHammer() {
        let cache = FeltTileCache()
        let keys = (0..<4).map { key(radius: 52, brush: 36 - $0, width: 307, height: 104) }
        let results = ResultBox()
        DispatchQueue.concurrentPerform(iterations: 64) { index in
            let tile = cache.tile(for: keys[index % keys.count])
            results.add(index % keys.count, tile.image)
        }
        let byKey = results.images
        #expect(byKey.count == keys.count)
        for images in byKey.values {
            #expect(images.allSatisfy { $0 === images[0] })
        }
        #expect(cache.statistics.entries == keys.count)
    }

    @Test("awaiting a tile rasterizes it once, off the calling thread, however many callers wait")
    @MainActor
    func rasterizedOffTheMainThread() async {
        let cache = FeltTileCache()
        #expect(cache.cached(base) == nil, "nothing is rasterized by asking")
        async let first = cache.rasterized(base)
        async let second = cache.rasterized(base)
        async let third = cache.rasterized(base)
        let images = await [first, second, third].map(\.image)
        #expect(images.allSatisfy { $0 === images[0] })
        let stats = cache.statistics
        #expect(stats.misses == 1 && stats.mainThreadMisses == 0)
        #expect(cache.cached(base)?.image === images[0])
    }

    @Test("a synchronous miss on the main thread is counted as one")
    @MainActor
    func mainThreadMissIsCounted() {
        let cache = FeltTileCache()
        _ = cache.tile(for: base)
        _ = cache.tile(for: base)
        #expect(cache.statistics.mainThreadMisses == 1)
    }

    @Test("a hit is far cheaper than a miss")
    func hitBeatsMiss() {
        var misses: [Double] = []
        var hits: [Double] = []
        for run in 0..<9 {
            let cache = FeltTileCache()
            let k = key(radius: 52, brush: 36 - run, width: 307, height: 104)
            misses.append(milliseconds { _ = cache.tile(for: k) })
            hits.append(milliseconds { _ = cache.tile(for: k) })
        }
        let miss = misses.sorted()[4]
        let hit = hits.sorted()[4]
        print("FELT_CACHE_TIMING median_miss_ms=\(miss) median_hit_ms=\(hit)")
        #expect(hit < miss / 5)
    }

    private func milliseconds(_ body: () -> Void) -> Double {
        let start = ContinuousClock.now
        body()
        let elapsed = (ContinuousClock.now - start).components
        return Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Int: [CGImage]] = [:]

    func add(_ index: Int, _ image: CGImage) {
        lock.lock()
        storage[index, default: []].append(image)
        lock.unlock()
    }

    var images: [Int: [CGImage]] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
