import Foundation
import os

// MARK: - Cache

/// Byte-bounded LRU of rasterized tiles. Safe from any thread; rasterizes outside the lock.
final class FeltTileCache: Sendable {
    struct Statistics: Equatable, Sendable {
        var hits = 0
        var misses = 0
        var entries = 0
        var bytes = 0
    }

    static let defaultByteLimit = 12 * 1024 * 1024
    static let shared = FeltTileCache()

    private struct Entry {
        let tile: FeltTile
        var lastUse: UInt64
    }

    private struct State {
        var entries: [FeltTileKey: Entry] = [:]
        var clock: UInt64 = 0
        var statistics = Statistics()
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let byteLimit: Int

    init(byteLimit: Int = FeltTileCache.defaultByteLimit) {
        self.byteLimit = byteLimit
    }

    var statistics: Statistics { state.withLock { $0.statistics } }

    func tile(for key: FeltTileKey) -> FeltTile {
        if let hit = lookup(key) { return hit }
        let tile = FeltRasterizer.rasterize(key)
        return store(tile, for: key)
    }

    private func lookup(_ key: FeltTileKey) -> FeltTile? {
        state.withLock { state in
            guard var entry = state.entries[key] else { return nil }
            state.clock += 1
            entry.lastUse = state.clock
            state.entries[key] = entry
            state.statistics.hits += 1
            return entry.tile
        }
    }

    /// A concurrent miss on the same key rasterizes twice; the first stored tile wins so callers share one image.
    private func store(_ tile: FeltTile, for key: FeltTileKey) -> FeltTile {
        state.withLock { state in
            state.statistics.misses += 1
            if let existing = state.entries[key] { return existing.tile }
            guard tile.byteCost <= byteLimit else { return tile }
            state.clock += 1
            state.entries[key] = Entry(tile: tile, lastUse: state.clock)
            state.statistics.bytes += tile.byteCost
            while state.statistics.bytes > byteLimit,
                  let oldest = state.entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
                state.entries[oldest.key] = nil
                state.statistics.bytes -= oldest.value.tile.byteCost
            }
            state.statistics.entries = state.entries.count
            return tile
        }
    }
}
