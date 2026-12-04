import Foundation
import Testing
@testable import Parentodo

/// Replays every formal trace (Fixtures/FormalTraces/tlc and /seed) through the real Swift code and
/// compares the whole Todo state after every step. Contract: the formal trace file of the shift plan.
@Suite("Formal trace replay through the real Swift shift code")
@MainActor
struct FormalTraceReplayTests {
    /// A listed trace fails because of an owner decision the model states and iOS does not do yet (catalog
    /// docs/policies/domain/schedule-shift-rules.md); `divergence` names the rule by its symptom. The list is empty
    /// since every decision of 2026-11-22 is in iOS. SR-006 (Q-03, today_out_of_range) and SR-065 (Q-05,
    /// invalid_chain_intent) are not listed: the replay skips those steps (serverOnlyRefusal, pinnedChainRefusal).
    struct KnownFailure: Decodable {
        let divergence: String
        /// The replay's report for the failing step, exactly. Any other failure of a listed trace fails the suite.
        let mismatch: String

        static let decision = "owner decision 2026-11-22"
    }

    /// Traces that must still fail, each in exactly the listed way (Fixtures/FormalTraces/known-failures.json, one
    /// entry per trace; the divergence names the rule by the symptom). A listed trace that starts to pass fails the
    /// suite, so the entry is removed once iOS is fixed and the list shrinks.
    static let knownFailures: [String: KnownFailure]? = {
        guard let url = FormalTraceCatalog.root?.appendingPathComponent("known-failures.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([String: KnownFailure].self, from: data)
    }()

    /// Actions the adapter may not drive, each with a reason. Empty: every contract action is driven.
    static let unsupportedActions: [String: String] = [:]

    static let minimumSeedTraces = 6

    /// The refusal only the server makes: SR-006 (Q-03), a client today more than a day from the server date. Swift
    /// has no server date, so the replay skips such a step and keeps the state, as FormalGraphSwiftPlan does
    /// (serverOnly). The model refuses it before any other check, so the state is the same either way.
    static let serverOnlyRefusal = "today_out_of_range"

    /// SR-065 (Q-05): the model refuses a pinned chain request. iOS has no such request: the chain call always sends a
    /// relativeOffset chainIntent (TodoLifecycleRequestContractTests), so the replay skips that step and keeps the
    /// state, as FormalGraphSwiftPlan does (pinnedChain).
    static let pinnedChainRefusal = "invalid_chain_intent"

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
        let knownFailures = Self.knownFailures
        #expect(knownFailures != nil, "Fixtures/FormalTraces/known-failures.json is missing or unreadable")
        for id in (knownFailures ?? [:]).keys {
            #expect(ids.contains(id), "known failure \(id) has no trace file")
        }
    }

    // Serialized: 318 cases at once on the main actor ran past the 60 s per-test allowance.
    @Test(
        "each trace replays step by step", .serialized, ProcessWideStateSerialized(),
        arguments: FormalTraceCatalog.traceIDs()
    )
    func replay(_ id: String) async throws {
        // Runs in the process's own zone. Moving the process zone here flips ungated tests that run beside
        // this one (seen: NotificationTextLocalizationTests briefing overflow), so a zone sweep belongs in its
        // own test run with TZ set for the whole process.
        let trace = try FormalTraceCatalog.load(id)
        for (index, step) in trace.steps.enumerated() where step.expect.error == Self.serverOnlyRefusal {
            print("SERVER-ONLY \(id) step \(index) \(step.action) \(step.target): \(Self.serverOnlyRefusal) is a server check "
                + "(SR-006); skipped when reached, state kept")
        }
        let problems = try await Self.replay(trace)
        if let known = Self.knownFailures?[id] {
            let label = "\(known.divergence), \(KnownFailure.decision)"
            if problems.isEmpty {
                Issue.record("\(id) is listed as a known failure (\(label)) but now passes. Remove the entry.")
            } else if problems != [known.mismatch] {
                let report = problems.joined(separator: "\n  ")
                Issue.record("\(id) fails in another way than its known failure (\(label)):\n  \(report)")
            } else {
                print("KNOWN-FAILURE \(id): \(label)\n  \(known.mismatch)")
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
            if !step.expect.ok, step.expect.error == serverOnlyRefusal { continue }
            if step.action == "ShiftChain", step.mode == "pinned" {
                if step.expect.error == pinnedChainRefusal { continue }
                return ["step \(index) \(step.action) \(step.target): a pinned chain request the model does not refuse "
                    + "with \(pinnedChainRefusal); iOS has no form for it"]
            }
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
