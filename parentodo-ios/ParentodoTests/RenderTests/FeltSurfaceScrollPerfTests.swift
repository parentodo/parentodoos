import SwiftUI
import Testing
import UIKit
@testable import Parentodo

// Scroll cost of felt rows against a plain-color control. Display-link intervals measure main-thread
// pacing, not render-server compositing, and a Debug build on a simulator says nothing about real devices.

private final class RowTally {
    var appeared = Set<Int>()
}

private struct ScrollRow: View {
    let index: Int
    let felt: Bool
    let tally: RowTally

    var body: some View {
        VStack(spacing: 24) {
            card
            capsule
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 30, leading: 24, bottom: 30, trailing: 24))
        .onAppear { tally.appeared.insert(index) }
    }

    @ViewBuilder private var card: some View {
        let node = Color.clear.frame(width: 327, height: 140)
        if felt {
            node.feltSurface(FeltSurface(color: .white, shape: .rounded(28), brushWidth: 21, shadow: FeltScenes.cardShadow))
        } else {
            node.background(Color.white)
        }
    }

    @ViewBuilder private var capsule: some View {
        let node = Color.clear.frame(width: 153.5, height: 52)
        if felt {
            node.feltSurface(FeltSurface(color: FeltScenes.pink, shape: .capsule, brushWidth: 18))
        } else {
            node.background(FeltScenes.pink)
        }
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
    var loadStart: String
    var loadEnd: String
    var setupMs: Double
    var setupMisses: Int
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
            "\(rowsAppeared)", f(Double(downOffset)), f(Double(upOffset)), "\(hits)", "\(misses)", f(setupMs),
            "\(setupMisses)",
        ].joined(separator: "\t")
    }

    private func f(_ value: Double) -> String { String(format: "%.2f", value) }

    static let header = ["variant", "load_start", "load_end", "frames", "interval_p50_ms", "interval_p95_ms",
                         "interval_max_ms", "over_16.7ms", "over_33ms", "step_p50_ms", "step_p95_ms", "step_max_ms",
                         "rows_appeared", "offset_after_down", "offset_after_back", "cache_hits", "cache_misses", "setup_ms",
                         "setup_misses"]
        .joined(separator: "\t")
}

private func loadAverages() -> String {
    var loads = [Double](repeating: 0, count: 3)
    getloadavg(&loads, 3)
    return loads.map { String(format: "%.1f", $0) }.joined(separator: "/")
}

@Suite("Felt surface scroll cost (D-28)", .serialized)
@MainActor
struct FeltSurfaceScrollPerfTests {
    private static let rowCount = 40

    private func findScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for sub in view.subviews { if let found = findScrollView(in: sub) { return found } }
        return nil
    }

    private func run(felt: Bool, saveFrameTo frameURL: URL?) async throws -> RunResult {
        let setupStart = CACurrentMediaTime()
        let setupStats = FeltTileCache.shared.statistics
        let tally = RowTally()
        let list = List(0..<Self.rowCount, id: \.self) { ScrollRow(index: $0, felt: felt, tally: tally) }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.95, green: 0.93, blue: 0.91))
        let host = UIHostingController(rootView: list)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 812)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let scroll = try #require(findScrollView(in: host.view), "list exposes its scroll view")
        scroll.layoutIfNeeded()
        let driver = ScrollDriver(scrollView: scroll)
        let capture = {
            guard let frameURL else { return }
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try? image.pngData()?.write(to: frameURL)
        }
        capture()
        let setupMs = (CACurrentMediaTime() - setupStart) * 1000
        let setupMisses = FeltTileCache.shared.statistics.misses - setupStats.misses
        let before = FeltTileCache.shared.statistics
        driver.lastRowAppeared = { tally.appeared.contains(Self.rowCount - 1) }
        driver.snapshot = {
            let now = FeltTileCache.shared.statistics
            return (tally.appeared.count, now.hits - before.hits, now.misses - before.misses)
        }
        let loadStart = loadAverages()
        await driver.run()
        let after = FeltTileCache.shared.statistics
        window.isHidden = true
        return RunResult(variant: felt ? "felt" : "plain", intervals: driver.intervals, steps: driver.stepSeconds,
                         rowsAppeared: tally.appeared.count, downOffset: driver.downOffset, upOffset: driver.upOffset,
                         hits: after.hits - before.hits, misses: after.misses - before.misses,
                         loadStart: loadStart, loadEnd: loadAverages(), setupMs: setupMs, setupMisses: setupMisses,
                         slowFrames: driver.slowFrames)
    }

    /// Cold-start diagnosis: plain first, then felt twice. Run it alone in a fresh process to see whether the
    /// first-pass spike follows the variant or the order.
    @Test("first scroll pass, plain then felt then felt")
    func coldStart() async throws {
        for felt in [false, true, true] {
            let result = try await run(felt: felt, saveFrameTo: nil)
            print("FELT_COLD \(result.variant) setup_ms=\(String(format: "%.0f", result.setupMs)) " +
                  "setup_misses=\(result.setupMisses) max_interval_ms=\(result.intervals.max().map { $0 * 1000 } ?? 0)")
            result.slowFrames.forEach { print("FELT_COLD_FRAME \(result.variant) \($0)") }
        }
    }

    /// Each pair stays under the plan's 60 s per-test allowance; the order alternates so drift hits both variants.
    @Test("scrolling felt cards down and back, interleaved with plain cards", arguments: 0..<5)
    func scrollCost(pair: Int) async throws {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FELT_OUT"] ?? NSTemporaryDirectory(),
                      isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let frameURL = pair == 0 ? out.appendingPathComponent("scroll-frame-felt.png") : nil
        var results: [RunResult] = []
        for felt in pair.isMultiple(of: 2) ? [true, false] : [false, true] {
            results.append(try await run(felt: felt, saveFrameTo: felt ? frameURL : nil))
        }
        results.forEach { $0.slowFrames.forEach { print("FELT_SLOW pair=\(pair) \($0)") } }
        ScrollReport.add(pair: pair, results: results)
        try ScrollReport.write(to: out.appendingPathComponent("scroll-perf.tsv"))
        print("FELT_SCROLL_TSV pair=\(pair)\n" + results.map(\.row).joined(separator: "\n"))
        for result in results {
            #expect(result.rowsAppeared == Self.rowCount, "every row appeared during the \(result.variant) run")
            #expect(result.downOffset > 8_000, "scrolled to the bottom")
            #expect(result.upOffset < 1, "scrolled back to the top")
            #expect(result.intervals.count > 100, "display link produced frames")
        }
        #expect(results.filter { $0.variant == "felt" }.allSatisfy { $0.hits > 0 })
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
