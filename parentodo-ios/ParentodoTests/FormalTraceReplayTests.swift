import Foundation
import Testing
@testable import Parentodo

/// Replays every formal trace (Fixtures/FormalTraces/tlc and /seed) through the real Swift code and
/// compares the whole Todo state after every step. Contract: the formal trace file of the shift plan.
@Suite("Formal trace replay through the real Swift shift code")
@MainActor
struct FormalTraceReplayTests {
    /// Traces that must still fail. Each names the bug or contract difference it shows. A listed trace that
    /// starts to pass fails the suite, so the entry is removed once the bug is fixed.
    static let knownFailures: [String: String] = [
        "seed/seed-node-custom-past-window.json":
            "stale trace (lane NR): step 2 expects a custom solo shift to stay relative; the corrected contract pins it",
        "seed/seed-node-done-successor.json":
            "stale trace (lane NR): step 1 moves a done successor; the corrected contract leaves done Todos in place"
    ]

    /// Actions the adapter may not drive, each with a reason. Empty: every contract action is driven.
    static let unsupportedActions: [String: String] = [:]

    static let minimumSeedTraces = 6

    @Test("the seed folder holds the Swift seed traces and every trace file decodes")
    func catalogLoads() throws {
        #expect(FormalTraceCatalog.fixtures != nil, "Fixtures is not bundled; see project.yml")
        let seeds = FormalTraceCatalog.traceIDs(in: "seed")
        let swiftSeeds = seeds.filter { $0.hasPrefix("seed/seed-swift-") }
        #expect(swiftSeeds.count >= Self.minimumSeedTraces, "seed-swift traces: \(swiftSeeds)")
        let tlc = FormalTraceCatalog.traceIDs(in: "tlc")
        print("FORMAL-TRACES tlc=\(tlc.count) seed=\(seeds.count)")
        for id in FormalTraceCatalog.traceIDs() {
            let trace = try FormalTraceCatalog.load(id)
            #expect(trace.version == 1, "\(id)")
            #expect(trace.model == "FuzzyDateScheduler", "\(id)")
            #expect(id.hasPrefix(trace.source + "/"), "\(id) says source \(trace.source)")
            #expect(!trace.steps.isEmpty, "\(id) has no steps")
        }
    }

    @Test("every allowlist entry names a trace that exists")
    func allowlistsNameRealTraces() {
        let ids = Set(FormalTraceCatalog.traceIDs())
        for id in Self.knownFailures.keys {
            #expect(ids.contains(id), "known failure \(id) has no trace file")
        }
    }

    @Test("each trace replays step by step", ProcessWideStateSerialized(), arguments: FormalTraceCatalog.traceIDs())
    func replay(_ id: String) async throws {
        // Runs in the process's own zone. Moving the process zone here flips ungated tests that run beside
        // this one (seen: NotificationTextLocalizationTests briefing overflow), so a zone sweep belongs in its
        // own test run with TZ set for the whole process.
        let problems = try await Self.replay(try FormalTraceCatalog.load(id))
        if let bug = Self.knownFailures[id] {
            if problems.isEmpty {
                Issue.record("\(id) is listed as a known failure (\(bug)) but now passes. Remove the entry.")
            } else {
                print("KNOWN-FAILURE \(id): \(bug)\n  " + problems.joined(separator: "\n  "))
            }
        } else {
            for problem in problems { Issue.record("\(id): \(problem)") }
        }
    }

    /// Returns the first divergence between the trace and the Swift code (empty when every step agrees).
    static func replay(_ trace: FormalTrace) async throws -> [String] {
        let adapter = try FormalTraceSwiftAdapter(trace: trace)
        var expected = trace.todos.sorted { $0.id < $1.id }
        for (index, step) in trace.steps.enumerated() {
            let outcome = try await adapter.perform(step)
            if let problem = try check(step, outcome: outcome, adapter: adapter, expected: &expected) {
                return ["step \(index) \(step.action) \(step.target): \(problem)"]
            }
        }
        return []
    }

    /// Compares one step's outcome and the whole state after it; moves `expected` to the step's expectation.
    private static func check(
        _ step: FormalTraceStep,
        outcome: FormalTraceSwiftAdapter.Outcome,
        adapter: FormalTraceSwiftAdapter,
        expected: inout [FormalTraceTodo]
    ) throws -> String? {
        if case .unsupported(let reason) = outcome {
            return unsupportedActions[step.action].map { "allowlisted UNSUPPORTED (\($0)); replay stopped" }
                ?? "UNSUPPORTED \(reason)"
        }
        if let problem = outcomeProblem(outcome, step: step) { return problem }
        if step.expect.ok {
            guard let todos = step.expect.todos else { return "expect.ok without todos" }
            expected = todos.sorted { $0.id < $1.id }
        }
        let actual = try adapter.state()
        return actual == expected ? nil : "state differs\n" + stateDiff(expected: expected, actual: actual)
    }

    private static func outcomeProblem(_ outcome: FormalTraceSwiftAdapter.Outcome, step: FormalTraceStep) -> String? {
        switch (outcome, step.expect.ok) {
        case (.applied, true), (.unsupported, _):
            return nil
        case (.applied, false):
            return "expected a refusal (\(step.expect.error ?? "any")) but Swift applied the step"
        case (.refused(_, let message), true):
            return "Swift refused (\(message ?? "no message")) but the trace expects ok"
        case (.refused(let code, let message), false):
            guard let wanted = step.expect.error, wanted != code else { return nil }
            return "Swift refused with \(code ?? "unmapped '\(message ?? "")'"), the trace expects \(wanted)"
        }
    }

    private static func stateDiff(expected: [FormalTraceTodo], actual: [FormalTraceTodo]) -> String {
        let ids = Set(expected.map(\.id)).union(actual.map(\.id)).sorted()
        return ids.compactMap { id -> String? in
            let want = expected.first { $0.id == id }
            let got = actual.first { $0.id == id }
            guard want != got else { return nil }
            return "    expected \(want?.description ?? "absent")\n    actual   \(got?.description ?? "absent")"
        }.joined(separator: "\n")
    }
}
