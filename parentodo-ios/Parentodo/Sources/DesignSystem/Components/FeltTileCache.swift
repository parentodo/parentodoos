import Foundation
import os

// MARK: - Cache

/// Byte-bounded LRU of rasterized tiles. Safe from any thread; rasterizes outside the lock.
///
/// The app never rasterizes on the main thread: a view reads `cached(_:)` and, on a miss, awaits
/// `rasterized(_:)`. `tile(for:)` rasterizes on the calling thread, for snapshots.
final class FeltTileCache: Sendable {
    struct Statistics: Equatable, Sendable {
        var hits = 0
        var misses = 0
        /// Misses rasterized on the main thread.
        var mainThreadMisses = 0
        var entries = 0
        var bytes = 0
    }

    /// Holds every tile `FeltPrewarm` lists at @3x (21.4 MB, measured) with room for a screen's own sizes.
    static let defaultByteLimit = 32 * 1024 * 1024
    static let shared = FeltTileCache()

    private struct Entry {
        let tile: FeltTile
        var lastUse: UInt64
    }

    private struct State {
        var entries: [FeltTileKey: Entry] = [:]
        var clock: UInt64 = 0
        var statistics = Statistics()
        /// Callers waiting on a key that is being rasterized off the main thread.
        var waiting: [FeltTileKey: [CheckedContinuation<FeltTile, Never>]] = [:]

        mutating func touch(_ key: FeltTileKey) -> FeltTile? {
            guard var entry = entries[key] else { return nil }
            clock += 1
            entry.lastUse = clock
            entries[key] = entry
            statistics.hits += 1
            return entry.tile
        }
    }

    private enum Claim: Sendable {
        case hit(FeltTile)
        case wait
        case rasterize
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let byteLimit: Int

    init(byteLimit: Int = FeltTileCache.defaultByteLimit) {
        self.byteLimit = byteLimit
    }

    var statistics: Statistics { state.withLock { $0.statistics } }

    var cachedKeys: Set<FeltTileKey> { state.withLock { Set($0.entries.keys) } }

    /// Drops every tile. Counters keep running.
    func removeAll() {
        state.withLock { state in
            state.entries.removeAll()
            state.statistics.bytes = 0
            state.statistics.entries = 0
        }
    }

    /// The tile if it is already rasterized. Never rasterizes.
    func cached(_ key: FeltTileKey) -> FeltTile? {
        state.withLock { $0.touch(key) }
    }

    func tile(for key: FeltTileKey) -> FeltTile {
        cached(key) ?? rasterize(key)
    }

    /// Rasterizes off the calling thread. Concurrent callers of one key share a single rasterization.
    func rasterized(_ key: FeltTileKey, priority: TaskPriority = .userInitiated) async -> FeltTile {
        await withCheckedContinuation { continuation in
            let claim = state.withLock { state -> Claim in
                if let tile = state.touch(key) { return .hit(tile) }
                let rasterizing = state.waiting[key] != nil
                state.waiting[key, default: []].append(continuation)
                return rasterizing ? .wait : .rasterize
            }
            switch claim {
            case let .hit(tile):
                continuation.resume(returning: tile)
            case .wait:
                break
            case .rasterize:
                Task.detached(priority: priority) {
                    let tile = self.rasterize(key)
                    let waiting = self.state.withLock { $0.waiting.removeValue(forKey: key) ?? [] }
                    waiting.forEach { $0.resume(returning: tile) }
                }
            }
        }
    }

    private func rasterize(_ key: FeltTileKey) -> FeltTile {
        let onMainThread = Thread.isMainThread
        return store(FeltRasterizer.rasterize(key), for: key, onMainThread: onMainThread)
    }

    /// A concurrent miss on the same key rasterizes twice; the first stored tile wins so callers share one image.
    private func store(_ tile: FeltTile, for key: FeltTileKey, onMainThread: Bool) -> FeltTile {
        state.withLock { state in
            state.statistics.misses += 1
            if onMainThread { state.statistics.mainThreadMisses += 1 }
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
