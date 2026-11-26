import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Scroll and first-render cost of DS surfaces with felt on against felt off, on a screen shaped like
// Home: section cards of todo rows with check circles, tags, time chips and grey capsules whose label
// widths vary. Display-link intervals measure main-thread pacing, not render-server compositing, and a
// Debug build on a simulator says nothing about real devices.

private final class RowTally {
    var appeared = Set<Int>()
}

private struct HomeRow: View {
    let index: Int
    let tally: RowTally

    private static let titles = ["予防接種", "1か月健診", "体重を書く", "おむつを買う", "保育園の見学"]
    private static let actions = ["編集", "リスケ", "あとで", "完了", "詳細を見る"]
    private static let times = ["9:00", "10:30", "15:15", "18:00"]
    private static let tags = ["健診", "準備", "記録"]

    var body: some View {
        DSCard(.section) {
            DSSectionHeader(
                "\(index + 1)日目", detail: "11/\(index % 28 + 1)", style: .card,
                accessory: .add(DSAction("追加", accessibilityIdentifier: "perf-add-\(index)") {})
            )
            ForEach(0..<3, id: \.self) { line in
                todo(index * 3 + line)
            }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 16, leading: 24, bottom: 16, trailing: 24))
        .onAppear { tally.appeared.insert(index) }
    }

    private func todo(_ n: Int) -> some View {
        DSListRow(Self.titles[n % Self.titles.count], style: .todo, leading: {
            Toggle("完了", isOn: .constant(n.isMultiple(of: 2))).toggleStyle(.dsCheck).labelsHidden()
        }, trailing: {
            HStack(spacing: DSSpacing.space8) {
                if n.isMultiple(of: 4) { DSTag(Self.tags[n / 4 % Self.tags.count]) }
                DSChip(.time(time: Self.times[n % Self.times.count]), accessibilityIdentifier: "perf-chip-\(n)") {}
                DSButton(Self.actions[n % Self.actions.count], variant: .grey, size: .row,
                         accessibilityIdentifier: "perf-action-\(n)") {}
            }
        })
    }
}

private struct HomeScreen: View {
    static let rowCount = 40
    let tally: RowTally

    var body: some View {
        VStack(spacing: 0) {
            DSNavigationHeader(title: "ホーム")
            List(0..<Self.rowCount, id: \.self) { HomeRow(index: $0, tally: tally) }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            DSCatalog.specimens(for: .tabBar)[0].make()
        }
        .dsSurface(.page)
    }
}

@MainActor
private final class ScrollDriver: NSObject {
    private enum Phase { case down, up }

    let scrollView: UIScrollView
    let speed: CGFloat = 3000
    private(set) var intervals: [Double] = []
    private(set) var stepSeconds: [Double] = []
    private(set) var slowFrames: [String] = []
    var snapshot: () -> (rows: Int, hits: Int, misses: Int) = { (0, 0, 0) }
    private(set) var downOffset: CGFloat = 0
    private(set) var upOffset: CGFloat = .nan
    var lastRowAppeared: () -> Bool = { true }
    private var phase = Phase.down
    private var lastTimestamp: CFTimeInterval = 0
    private var finished: (() -> Void)?

    init(scrollView: UIScrollView) {
        self.scrollView = scrollView
    }

    func run() async {
        await withCheckedContinuation { continuation in
            finished = { continuation.resume() }
            CADisplayLink(target: self, selector: #selector(tick(_:))).add(to: .main, forMode: .common)
        }
    }

    /// A lazy List grows its content size as rows are realized, so the bottom is re-read every frame.
    @objc private func tick(_ link: CADisplayLink) {
        defer { lastTimestamp = link.timestamp }
        guard lastTimestamp > 0 else { return }
        let dt = link.timestamp - lastTimestamp
        intervals.append(dt)
        let bottom = scrollView.contentSize.height - scrollView.bounds.height
        let step = CGFloat(dt) * speed
        let target = phase == .down ? min(scrollView.contentOffset.y + step, bottom)
                                    : max(scrollView.contentOffset.y - step, 0)
        let begin = CACurrentMediaTime()
        scrollView.contentOffset = CGPoint(x: 0, y: target)
        scrollView.layoutIfNeeded()
        stepSeconds.append(CACurrentMediaTime() - begin)
        if dt > 0.025 || intervals.count <= 3 {
            let now = snapshot()
            slowFrames.append(String(format: "frame=%d dt=%.1fms step=%.1fms offset=%.0f rows=%d hits=%d misses=%d",
                                     intervals.count, dt * 1000, stepSeconds[stepSeconds.count - 1] * 1000,
                                     Double(target), now.rows, now.hits, now.misses))
        }
        if phase == .down, target >= bottom, lastRowAppeared() {
            downOffset = target
            phase = .up
        } else if phase == .up, target <= 0 {
            upOffset = scrollView.contentOffset.y
            link.invalidate()
            finished?()
            finished = nil
        }
    }
}

private struct RunResult {
    var variant: String
    var intervals: [Double]
    var steps: [Double]
    var rowsAppeared: Int
    var downOffset: CGFloat
    var upOffset: CGFloat
    var hits: Int
    var misses: Int
    var mainThreadMisses: Int
    var loadStart: String
    var loadEnd: String
    var slowFrames: [String]

    static func percentile(_ values: [Double], _ p: Double) -> Double {
        let sorted = values.sorted()
        return sorted[min(Int(Double(sorted.count - 1) * p), sorted.count - 1)] * 1000
    }

    var row: String {
        let ms = intervals.map { $0 * 1000 }
        return [
            variant, loadStart, loadEnd, "\(intervals.count + 1)",
            f(Self.percentile(intervals, 0.5)), f(Self.percentile(intervals, 0.95)), f(ms.max() ?? 0),
            "\(ms.filter { $0 > 16.7 }.count)", "\(ms.filter { $0 > 33 }.count)",
            f(Self.percentile(steps, 0.5)), f(Self.percentile(steps, 0.95)), f((steps.max() ?? 0) * 1000),
            "\(rowsAppeared)", f(Double(downOffset)), f(Double(upOffset)), "\(hits)", "\(misses)",
            "\(mainThreadMisses)",
        ].joined(separator: "\t")
    }

    private func f(_ value: Double) -> String { String(format: "%.2f", value) }

    static let header = ["variant", "load_start", "load_end", "frames", "interval_p50_ms", "interval_p95_ms",
                         "interval_max_ms", "over_16.7ms", "over_33ms", "step_p50_ms", "step_p95_ms", "step_max_ms",
                         "rows_appeared", "offset_after_down", "offset_after_back", "cache_hits", "cache_misses",
                         "main_thread_misses"]
        .joined(separator: "\t")
}

private func loadAverages() -> String {
    var loads = [Double](repeating: 0, count: 3)
    getloadavg(&loads, 3)
    return loads.map { String(format: "%.1f", $0) }.joined(separator: "/")
}

private func milliseconds(since start: CFTimeInterval) -> Double { (CACurrentMediaTime() - start) * 1000 }

@Suite("Felt surface scroll cost (D-28)", .serialized)
@MainActor
struct FeltSurfaceScrollPerfTests {
    private var out: URL {
        let path = ProcessInfo.processInfo.environment["FELT_OUT"] ?? NSTemporaryDirectory()
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func findScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for sub in view.subviews { if let found = findScrollView(in: sub) { return found } }
        return nil
    }

    /// SwiftUI builds the List's scroll view on a later run-loop turn than the first layout. Waits until the
    /// list exposes it and its first row appeared, bounded at 120 s (a wide bound: a loaded Mac must not fail it).
    private func waitForList(in view: UIView, tally: RowTally) async throws -> UIScrollView {
        let deadline = ContinuousClock.now.advanced(by: .seconds(120))
        while true {
            view.layoutIfNeeded()
            if let scroll = findScrollView(in: view), !tally.appeared.isEmpty { return scroll }
            guard ContinuousClock.now < deadline else {
                let found = findScrollView(in: view) != nil
                Issue.record("list not ready in 120 s: scroll view found \(found), rows appeared \(tally.appeared.count)")
                throw ListWaitTimeout()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private struct ListWaitTimeout: Error {}

    private func makeWindow(_ root: some View) -> (UIWindow, UIView) {
        let host = UIHostingController(rootView: root)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.makeKeyAndVisible()
        return (window, host.view)
    }

    private func draw(_ window: UIWindow) -> UIImage {
        UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// Fills the cache with the prewarm list. Not `FeltPrewarm.start`, which runs once per process, while
    /// the first-render test empties the cache between its passes.
    private func prewarm(_ window: UIWindow) async {
        let scale = window.traitCollection.displayScale
        for key in FeltPrewarm.keys(displayScale: scale, in: EnvironmentValues()) {
            _ = await FeltTileCache.shared.rasterized(key)
        }
    }

    private func run(felt: DSFelt, saveFrameTo frameURL: URL?) async throws -> RunResult {
        let tally = RowTally()
        let (window, view) = makeWindow(HomeScreen(tally: tally).dsFelt(felt))
        await prewarm(window)
        let scroll = try await waitForList(in: view, tally: tally)
        scroll.layoutIfNeeded()
        if let frameURL { try? draw(window).pngData()?.write(to: frameURL) }
        let driver = ScrollDriver(scrollView: scroll)
        let before = FeltTileCache.shared.statistics
        driver.lastRowAppeared = { tally.appeared.contains(HomeScreen.rowCount - 1) }
        driver.snapshot = {
            let now = FeltTileCache.shared.statistics
            return (tally.appeared.count, now.hits - before.hits, now.misses - before.misses)
        }
        let loadStart = loadAverages()
        await driver.run()
        let after = FeltTileCache.shared.statistics
        window.isHidden = true
        return RunResult(variant: felt == .on ? "on" : "off", intervals: driver.intervals, steps: driver.stepSeconds,
                         rowsAppeared: tally.appeared.count, downOffset: driver.downOffset, upOffset: driver.upOffset,
                         hits: after.hits - before.hits, misses: after.misses - before.misses,
                         mainThreadMisses: after.mainThreadMisses - before.mainThreadMisses,
                         loadStart: loadStart, loadEnd: loadAverages(), slowFrames: driver.slowFrames)
    }

    private enum FirstRender: String, CaseIterable {
        /// The plain painter: what dev/build draws.
        case off
        /// Felt with an empty cache, rasterized off the main thread (the app's path before prewarm ends).
        case coldDeferred = "on_cold_deferred"
        /// Felt with every tile cached (the app's path after prewarm).
        case warm = "on_warm"
        /// Felt with an empty cache, rasterized during layout: what the deferred path avoids.
        case coldInline = "on_cold_inline"
    }

    /// First render of the Home-shaped screen: time until the first layout pass returns, until the render
    /// server has drawn a frame (`drawHierarchy` waits for pending updates, so tiles that finish meanwhile
    /// are in it), and for a cold cache until the last tile it asked for is in.
    private func firstRender(_ variant: FirstRender) async throws -> String {
        let cache = FeltTileCache.shared
        let tally = RowTally()
        let screen = HomeScreen(tally: tally)
            .dsFelt(variant == .off ? .off : .on)
            .feltRasterization(variant == .coldInline ? .inline : .deferred)
        if variant == .warm {
            // One throwaway pass fills the cache with this screen's own tiles.
            let (window, view) = makeWindow(screen.feltRasterization(.inline))
            await prewarm(window)
            view.layoutIfNeeded()
            _ = draw(window)
            window.isHidden = true
        } else {
            cache.removeAll()
        }
        let before = cache.statistics
        let load = loadAverages()
        let start = CACurrentMediaTime()
        let (window, view) = makeWindow(screen)
        view.layoutIfNeeded()
        let layoutMs = milliseconds(since: start)
        let layoutMisses = cache.statistics.misses - before.misses
        _ = draw(window)
        let firstFrameMs = milliseconds(since: start)
        let firstFrameMisses = cache.statistics.misses - before.misses

        var settledMs = firstFrameMs
        var misses = firstFrameMisses
        var quiet = 0
        while quiet < 10 {
            try await Task.sleep(for: .milliseconds(30))
            let now = cache.statistics.misses - before.misses
            if now == misses {
                quiet += 1
            } else {
                misses = now
                quiet = 0
                settledMs = milliseconds(since: start)
            }
        }
        let after = cache.statistics
        window.isHidden = true
        return [variant.rawValue, load, String(format: "%.1f", layoutMs), "\(layoutMisses)",
                String(format: "%.1f", firstFrameMs), "\(firstFrameMisses)",
                String(format: "%.1f", settledMs), "\(misses)", "\(after.mainThreadMisses - before.mainThreadMisses)",
                "\(after.hits - before.hits)"].joined(separator: "\t")
    }

    @Test("first render of the Home-shaped screen: felt off, cold, warm, and cold rasterized inline")
    func coldStart() async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var rows = [["round", "variant", "load", "layout_ms", "layout_misses", "first_frame_ms", "first_frame_misses",
                     "last_tile_ms", "misses", "main_thread_misses", "cache_hits"].joined(separator: "\t")]
        // One unmeasured pass first: the first hosting controller of a process pays for SwiftUI's own setup.
        _ = try await firstRender(.off)
        for round in 0..<5 {
            let order = FirstRender.allCases
            for variant in order[(round % order.count)...] + order[..<(round % order.count)] {
                rows.append("\(round)\t" + (try await firstRender(variant)))
            }
        }
        try rows.joined(separator: "\n").write(to: out.appendingPathComponent("first-render.tsv"), atomically: true,
                                                encoding: .utf8)
        print("FELT_FIRST_RENDER_TSV\n" + rows.joined(separator: "\n"))
    }

    /// Each pair stays under the plan's 60 s per-test allowance; the order alternates so drift hits both variants.
    @Test("scrolling the Home-shaped list down and back, felt on interleaved with felt off", arguments: 0..<5)
    func scrollCost(pair: Int) async throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let frameURL = pair == 0 ? out.appendingPathComponent("scroll-frame-on.png") : nil
        var results: [RunResult] = []
        for felt in pair.isMultiple(of: 2) ? [DSFelt.on, .off] : [.off, .on] {
            results.append(try await run(felt: felt, saveFrameTo: felt == .on ? frameURL : nil))
        }
        results.forEach { $0.slowFrames.forEach { print("FELT_SLOW pair=\(pair) \($0)") } }
        ScrollReport.add(pair: pair, results: results)
        try ScrollReport.write(to: out.appendingPathComponent("scroll-perf.tsv"))
        print("FELT_SCROLL_TSV pair=\(pair)\n" + results.map(\.row).joined(separator: "\n"))
        for result in results {
            #expect(result.rowsAppeared == HomeScreen.rowCount, "every row appeared during the \(result.variant) run")
            #expect(result.downOffset > 8_000, "scrolled to the bottom")
            #expect(result.upOffset < 1, "scrolled back to the top")
            #expect(result.intervals.count > 100, "display link produced frames")
            #expect(result.mainThreadMisses == 0, "no tile was rasterized on the main thread while scrolling")
        }
        #expect(results.filter { $0.variant == "on" }.allSatisfy { $0.hits > 0 }, "the felt run drew felt")
    }
}

@MainActor
private enum ScrollReport {
    private static var rows: [Int: [String]] = [:]

    static func add(pair: Int, results: [RunResult]) {
        rows[pair] = results.map { "\(pair)\t" + $0.row }
    }

    static func write(to url: URL) throws {
        let body = rows.keys.sorted().flatMap { rows[$0] ?? [] }
        try (["pair\t" + RunResult.header] + body).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
