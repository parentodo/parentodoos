import Foundation
import Testing
@testable import Parentodo

/// Replays every edge of the core pass's state graph (Fixtures/FormalStateGraph) through the real Swift code: for
/// every state the bounded model reaches (StateGraph.cfg, MaxSteps 4) and every action it enables there, Swift must
/// produce the model's successor or the model's refusal. Each edge starts from its own model state, so one wrong edge
/// cannot hide another. FormalGraphSwiftPlan says which edges are driven.
///
/// A driven edge a knownDifferences rule matches must differ, in one of the rule's signatures; every other driven
/// edge must match. So a fix, or a difference of another kind, fails the shard that holds the edge.
@Suite("Formal state graph replay through the real Swift shift code", .serialized)
@MainActor
struct FormalStateGraphReplayTests {
    struct Rule {
        let id: String
        let decision: String
        let matches: (FormalGraphEdge, FormalGraphState) -> Bool
        /// Every way a matched edge may differ.
        let signatures: Set<String>
    }

    /// Owner decisions of 2026-11-22 the model states and iOS does not do yet (catalog
    /// docs/policies/domain/schedule-shift-rules.md). A code lane that implements one deletes its rule. The first
    /// rule that matches an edge owns it.
    static let knownDifferences: [Rule] = [
        Rule(
            id: "SR-045",
            decision: "a chain shift of a done target is refused (not_pending) and nothing moves; "
                + "iOS shiftWithChain drops the done target and still moves its pending successors",
            matches: { edge, state in edge.step.action == "ShiftChain" && state.todos[edge.step.target].done },
            signatures: ["outcome:applied", "reason:past_window", "reason:not_in_guide_chain"]
        ),
        Rule(
            id: "SR-045 solo",
            decision: "a solo shift of a done target is refused (not_pending), as the server does; "
                + "iOS shiftSolo moves the done Todo",
            matches: { edge, state in edge.step.action == "ShiftSolo" && state.todos[edge.step.target].done },
            signatures: ["outcome:applied", "reason:past_window"]
        ),
        Rule(
            id: "SR-067",
            decision: "a chain shift of a custom target moves that one Todo, pinned; iOS refuses it (not in a Guide chain)",
            matches: { edge, _ in edge.step.action == "ShiftChain" && edge.step.target == 3 },
            signatures: ["outcome:refused:not_in_guide_chain", "reason:not_in_guide_chain"]
        ),
        Rule(
            id: "SR-090 (Q-06)",
            decision: "Complete refuses an occurred_on after today (future_occurrence); iOS toggleTodo records it",
            matches: { edge, state in edge.step.action == "Complete" && (edge.step.occurredOn ?? .min) > state.today },
            signatures: ["outcome:applied"]
        )
    ]

    /// How FormalGraphSwiftPlan sorts the edges, and how many driven edges each rule owns; both follow from the
    /// fixtures alone. A change here means the plan or a rule now covers other edges.
    static let expectedDispositions = [
        "drive": 1_920_216, "pinnedChain SR-065": 38876, "sameInput": 360_780, "serverOnly SR-006": 3120
    ]
    static let expectedRuleEdges = [
        "SR-045": 80808, "SR-045 solo": 161_616, "SR-067": 111_332, "SR-090 (Q-06)": 110_506
    ]

    /// Per shard, how many driven edges each rule owns per signature (Fixtures/FormalStateGraphRuleCensus.json). The
    /// rule totals above follow from the fixtures; this pin follows from the Swift run, so an edge that turns from one
    /// listed signature into another (a refusal into an applied move, say) fails its shard. A shard with no rule edge
    /// is absent. Rebuild the file from the STATE-GRAPH-SWIFT-RULES lines of a unit run after the graph changes.
    nonisolated static let ruleCensus: [String: [String: Int]]? = {
        guard let url = FormalGraphBundle.folder?.deletingLastPathComponent()
                .appendingPathComponent("FormalStateGraphRuleCensus.json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode([String: [String: [String: Int]]].self, from: data) else { return nil }
        return file["shards"]
    }()

    /// Shards hold equal numbers of driven edges, each a few seconds on the M4, so a shard stays inside the test plan's
    /// 60 s allowance on a slower machine.
    nonisolated static let shardCount = 256

    static var graph: FormalStateGraph {
        get throws { try FormalStateGraph.shared.get() }
    }

    static let plan: Result<FormalGraphSwiftPlan, Error> = Result { FormalGraphSwiftPlan(graph: try graph) }

    @Test("the graph holds every edge graph.json counts, and every Swift input has one expectation")
    func graphLoads() throws {
        let graph = try Self.graph
        let plan = try Self.plan.get()
        #expect(graph.header.model == "FuzzyDateScheduler")
        #expect(graph.states.count == graph.header.counts.states)
        #expect(graph.edges.count == graph.header.counts.edges)
        #expect(graph.edgesBySource.count == graph.header.counts.sources)
        #expect(plan.problems.isEmpty, "\(plan.problems.prefix(10))")
        var dispositions: [String: Int] = [:]
        var rules: [String: Int] = [:]
        for (index, disposition) in plan.dispositions.enumerated() {
            dispositions[Self.name(disposition), default: 0] += 1
            guard disposition == .drive else { continue }
            let edge = graph.edges[index]
            if let rule = Self.knownDifferences.first(where: { $0.matches(edge, graph.states[edge.source]) }) {
                rules[rule.id, default: 0] += 1
            }
        }
        print("STATE-GRAPH-SWIFT plan \(dispositions.sorted { $0.key < $1.key }) rules \(rules.sorted { $0.key < $1.key })")
        #expect(dispositions == Self.expectedDispositions)
        #expect(rules == Self.expectedRuleEdges)
    }

    @Test("each shard of the state graph replays edge by edge", arguments: 0..<shardCount)
    func replayShard(_ shard: Int) async throws {
        let graph = try Self.graph
        let plan = try Self.plan.get()
        let driver = try FormalGraphSwiftDriver(header: graph.header)
        let first = shard * plan.driven.count / Self.shardCount
        let last = (shard + 1) * plan.driven.count / Self.shardCount
        var census: [String: Int] = [:]
        var problems: [String] = []
        var driven = 0
        let clock = ContinuousClock()
        let started = clock.now
        for index in plan.driven[first..<last] {
            let edge = graph.edges[index]
            let state = graph.states[edge.source]
            let (outcome, after) = try await driver.run(edge.step, from: state)
            driven += 1
            let found = Self.differences(outcome, after, model: edge.outcome, expected: graph.states[edge.destination].todos)
            let rule = Self.knownDifferences.first { $0.matches(edge, state) }
            let label = rule.map { "\($0.id) " } ?? ""
            for signature in found { census[label + signature, default: 0] += 1 }
            let problem: String?
            switch (rule, found.isEmpty) {
            case (nil, true): problem = nil
            case (nil, false): problem = "differs from the model with no rule: \(found)"
            case (let rule?, true): problem = "\(rule.id) is listed (\(rule.decision)) but the edge now matches. Remove the rule"
            case (let rule?, false):
                problem = Set(found).isSubset(of: rule.signatures) ? nil
                    : "\(rule.id) differs in another way than the rule says: \(found)"
            }
            if let problem {
                problems.append("edge \(index) \(edge.step) model=\(edge.outcome) from \(state): \(problem); Swift gave \(after)")
            }
        }
        print("STATE-GRAPH-SWIFT shard=\(shard) driven=\(driven) problems=\(problems.count) elapsed=\(clock.now - started) "
            + "census=\(census.sorted { $0.key < $1.key })")
        for problem in problems.prefix(10) { Issue.record("\(problem)") }
        #expect(problems.isEmpty, "shard \(shard): \(problems.count) edges fail")
        let rules = census.filter { key, _ in Self.knownDifferences.contains { key.hasPrefix($0.id + " ") } }
        let encoded = try JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])
        print("STATE-GRAPH-SWIFT-RULES shard=\(shard) \(String(decoding: encoded, as: UTF8.self))")
        let pinned = try #require(Self.ruleCensus, "Fixtures/FormalStateGraphRuleCensus.json is missing or unreadable")
        let why = "shard \(shard): the rule edges per signature are not the pinned ones. A fix moves edges out of a rule "
            + "(shrink or delete it); another difference moves edges between signatures"
        #expect(rules == pinned[String(shard)] ?? [:], Comment(rawValue: why))
    }

    static func name(_ disposition: FormalGraphSwiftPlan.Disposition) -> String {
        switch disposition {
        case .drive: return "drive"
        case .sameInput: return "sameInput"
        case .serverOnly: return "serverOnly SR-006"
        case .pinnedChain: return "pinnedChain SR-065"
        }
    }

    static func differences(
        _ outcome: FormalGraphSwiftDriver.Outcome, _ after: [FormalGraphTodo], model: String, expected: [FormalGraphTodo]
    ) -> [String] {
        switch (outcome, model) {
        case (.applied, "ok"):
            break
        case (.applied, _):
            return ["outcome:applied"]
        case (.refused(let reason), "ok"):
            return ["outcome:refused:\(reason)"]
        case (.refused(let reason), let wanted) where reason != wanted:
            return ["reason:\(reason)"]
        default:
            break
        }
        return zip(after, expected).enumerated().flatMap { index, pair -> [String] in
            let (got, want) = pair
            let id = "t\(index + 1)"
            var fields: [String] = []
            if got.start != want.start || got.end != want.end { fields.append("\(id).window") }
            if got.done != want.done { fields.append("\(id).status") }
            if got.occurredOn != want.occurredOn { fields.append("\(id).occurredOn") }
            if got.intent != want.intent { fields.append("\(id).intent") }
            return fields
        }
    }
}
