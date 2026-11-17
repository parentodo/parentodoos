import SwiftUI
import os

// MARK: - Prewarm
//
// A felt tile costs tens of milliseconds to rasterize, so the tiles the DS recipes use at their token
// sizes are rasterized once, off the main thread, before a screen asks for them. A tile's key does not
// depend on a long node's length, so one size per recipe covers every width a label can give it.

public enum FeltPrewarm {
    /// Tiles are keyed by scale and by the colors the environment resolves (Increase Contrast changes them).
    private struct Run: Hashable {
        let scale: Int
        let contrast: ColorSchemeContrast
    }

    private static let started = OSAllocatedUnfairLock(initialState: [Run: Task<Void, Never>]())

    /// Call at app launch with the window's environment, and from the first felt surface that misses.
    /// Later calls for the same scale and contrast return the first run.
    @discardableResult
    static func start(displayScale: CGFloat, in environment: EnvironmentValues) -> Task<Void, Never> {
        // Every surface that misses calls this on the main thread, so the keys are built only for the first.
        started.withLockUnchecked { started in
            let run = Run(scale: Int(displayScale.rounded()), contrast: environment.colorSchemeContrast)
            if let running = started[run] { return running }
            let keys = keys(displayScale: displayScale, in: environment)
            let task = Task.detached(priority: .utility) {
                await rasterize(keys, into: .shared)
            }
            started[run] = task
            return task
        }
    }

    static func rasterize(_ keys: [FeltTileKey], into cache: FeltTileCache) async {
        for key in keys {
            _ = await cache.rasterized(key, priority: .utility)
        }
    }

    static func keys(displayScale: CGFloat, in environment: EnvironmentValues) -> [FeltTileKey] {
        var seen = Set<FeltTileKey>()
        return nodes.compactMap { node in
            node.surface.felt?.tileKey(size: node.size, scale: displayScale, in: environment)
        }
        .filter { seen.insert($0).inserted }
    }

    /// Long enough on both axes that the key holds no node length.
    private static let long: CGFloat = 240

    private static func wide(_ surface: DSSurface, height: CGFloat) -> (surface: DSSurface, size: CGSize) {
        (surface, CGSize(width: long, height: height))
    }

    private static func square(_ surface: DSSurface, _ side: CGFloat) -> (surface: DSSurface, size: CGSize) {
        (surface, CGSize(width: side, height: side))
    }

    private static func large(_ surface: DSSurface) -> (surface: DSSurface, size: CGSize) {
        square(surface, long)
    }

    /// Every recipe at the node sizes its component gives it. A capsule's radius is half its height, so
    /// each capsule height is its own tile, and an icon-only button is a circle of that height.
    static var nodes: [(surface: DSSurface, size: CGSize)] {
        var nodes: [(surface: DSSurface, size: CGSize)] = []
        for variant in DSButton.Variant.allCases {
            for state in DSControlState.allCases {
                let paint = DSButtonPalette.paint(variant, state)
                for size in DSButton.Size.allCases {
                    let metrics = size.metrics
                    let surface = DSSurface.capsule(fill: paint.fill, feltWidth: metrics.feltWidth, line: paint.line)
                    nodes.append(wide(surface, height: metrics.height))
                    nodes.append(square(surface, metrics.height))
                }
            }
        }
        nodes.append(wide(.capsule(fill: DSColor.fillMuted, feltWidth: DSFeltWidth.card), height: DSControlHeight.chip))
        for isSelected in [false, true] {
            nodes.append(large(.optionChip(isSelected: isSelected)))
            for (index, count) in [(0, 1), (0, 3), (1, 3), (2, 3)] {
                nodes.append(large(.segmentCell(index: index, count: count, isSelected: isSelected)))
            }
        }
        for isOn in [false, true] {
            for isEnabled in [false, true] {
                nodes.append((
                    .toggleTrack(isOn: isOn, isEnabled: isEnabled),
                    CGSize(width: DSComponentWidth.toggleTrack, height: DSControlHeight.toggle)
                ))
            }
        }
        for isEnabled in [false, true] {
            nodes.append(square(.checkCircle(isOn: true, isEnabled: isEnabled), DSControlHeight.check))
        }
        for badge in DSCheckBadge.Size.allCases {
            let ring = DSFeltWidth.avatar * badge.diameter / DSControlHeight.check
            nodes.append(square(.checkCircle(isOn: true, isEnabled: true, ring: ring), badge.diameter))
        }
        nodes += DSAvatarSize.allCases.map { square(.avatar(ring: $0.ring), $0.diameter) }
        for flag in [false, true] {
            nodes.append(square(.backCircle(onPhoto: flag), DSControlHeight.iconButton))
            nodes.append(square(.addCircle(soft: flag), DSControlHeight.addIcon))
            nodes.append(large(.actionBar(raised: flag)))
        }
        nodes += [
            .sectionCard, .contentCard, .memberCard, .filterPanel, .dialog, .header, .tabBar, .tag,
            .field(.idle)
        ].map(large)
        return nodes
    }
}
