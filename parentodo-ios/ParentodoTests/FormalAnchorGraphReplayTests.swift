import CryptoKit
import Foundation
import Testing
@testable import Parentodo

/// Replays every client edge of the three M-ANCHOR graphs (Fixtures/FormalAnchorGraph/{shift,shapes,recalc}) through
/// the real Swift code (FormalAnchorGraphDriver), SubscribeStale (a stale device's Guide create) included. Server
/// actions (Recalc*, member writes other than EditBirth) are counted here and replayed by
/// functions/test/formal-anchor-graph-replay.test.js. Reanchor is counted here too; it has no handler on either side
/// yet (AR-09, AR-10), and Node counts it apart. RestoreTodo runs on both sides: here through clientLifecycleFields
/// with the anchor documents the restore transaction reads (Q-07), in Node through the restoreTodo callable.
/// Edges whose Swift input is the same (the source state without the server's ops, and the step) run once and are
/// compared with each edge's own expectation.
///
/// Every difference must be owned by the first knownDifferences rule that matches its edge, in one of that rule's
/// signatures. G36 cannot be predicted per edge without a second implementation of the window rules, so the differing
/// edges are pinned per shard instead: Fixtures/FormalAnchorGraph/swift-known-differences.txt holds, for each shard,
/// each "rule action signature" with its edge count and the sha256 prefix of its edge numbers. A fix, or a difference
/// of another kind, changes a pin and fails the shard. After a fix (or a change of shardCounts), rerun and copy the
/// "ANCHOR-GRAPH-SWIFT pin" lines of the log into that file (scripts/verify has no generator; the format is one
/// "<shard>\t<entries>" line per shard). G36 owns an ok>past_window flip only when t2's end decides it: the same
/// shift run without the floor must differ from the model in t2.end alone, with that end before today. Else the flip
/// gets the extra signature "G36.floor", which no rule owns, so a past-floor defect fails even after a re-pin. A
/// past_window>ok flip is owned only when the code moved t2 and every Todo it moved ends on or after today.
///
/// Loading a graph takes about 57 s on an Intel gate Mac at a clean time and about 126 s under load (recalc), and a shard that follows a test-process
/// restart loads it again, so each test gets 5 minutes instead of the test plan's 60 s default.
@Suite("Formal anchor graph replay through the real Swift code", .serialized, .timeLimit(.minutes(25)))
@MainActor
struct FormalAnchorGraphReplayTests {
    struct Rule {
        let id: String
        let decision: String
        let matches: (AnchorStep, AnchorState) -> Bool
        /// Every way a matched edge may differ.
        let signatures: Set<String>
    }

    /// Decisions the model states and iOS does not do yet. A code lane that implements one deletes its rule. The
    /// first rule that matches an edge owns it.
    static let knownDifferences: [Rule] = [
        Rule(
            id: "G36+LC-PROV",
            decision: "both rules below on one edge: the restore of a cascade-archived R2 Todo with a user offset",
            matches: { step, state in
                step.action == "RestoreTodo" && step.target == 1 && restoresWithOffset(state.todos[1])
                    && state.todos[1]?.byCascade == true
            },
            signatures: ["t2.end", "t2.byCascade"]
        ),
        Rule(
            id: "G36",
            decision: "SR-023: an R2 (month-duration) window ends where the contract's resolveWindow says; the code's "
                + "end differs, and so can the past-window refusal that reads it, and the end a restore recomputes "
                + "with a user offset (Q-07; Node pins the same rule)",
            matches: { step, state in
                (step.action.hasPrefix("Shift") && state.todos[1] != nil)
                    || (step.action == "RestoreTodo" && step.target == 1 && restoresWithOffset(state.todos[1]))
            },
            signatures: ["t2.end", "outcome:ok>past_window", "outcome:past_window>ok"]
        ),
        Rule(
            id: "LC-ROW",
            decision: "a birth-date edit writes birth_date and birth_civil_date only; iOS memberBirthDateUpdate still "
                + "writes anchors[]",
            matches: { step, _ in step.action == "EditBirth" },
            signatures: ["member.row"]
        ),
        Rule(
            id: "LC-PROV",
            decision: "a manual restore of a Todo the member cascade archived clears that cascade mark; "
                + "clientLifecycleFields (and functions todo-lifecycle.js) keep member_archive_provenance, so a later "
                + "member restore can revive a Todo the user archived by hand (owner decision 2026-11-24, issue #103; "
                + "a code fix lane follows)",
            matches: { step, state in step.action == "RestoreTodo" && state.todos[step.target]?.byCascade == true },
            signatures: ["t1.byCascade", "t2.byCascade", "t3.byCascade"]
        )
    ]

    /// The code's recomputed end differs from G36's only when the restored R2 Todo has a non-zero relative offset.
    static func restoresWithOffset(_ todo: AnchorTodo?) -> Bool {
        guard let todo, todo.status == "a", todo.prev == "p", case let .relative(months, days) = todo.intent else {
            return false
        }
        return months != 0 || days != 0
    }

    /// How FormalAnchorGraphPlan sorts each graph's edges; this follows from the fixtures alone.
    static let expectedDispositions: [String: [String: Int]] = [
        "shift": [
            "drive Complete": 68_553,
            "drive Revert": 7740,
            "drive ShiftChain": 274_212,
            "drive ShiftSolo": 548_424,
            "server Reanchor": 588,
        ],
        "shapes": [
            "drive Complete": 25_042,
            "drive EditBirth": 12_422,
            "drive Revert": 6755,
            "drive ShiftSolo": 100_168,
            "sameInput Complete": 2872,
            "sameInput EditBirth": 1001,
            "sameInput Revert": 497,
            "sameInput ShiftSolo": 11_488,
            "server ArchiveMember": 11_275,
            "server Reanchor": 4139,
            "server RecalcApplyFinalize": 618,
            "server RecalcGenerate": 55,
            "server RecalcSeal": 4815,
            "server RestoreMember": 2784,
        ],
        "recalc": [
            "drive ArchiveTodo": 243_015,
            "drive Complete": 183_865,
            "drive EditBirth": 152_791,
            "drive RestoreTodo": 145_036,
            "drive Revert": 59_150,
            "drive ShiftChain": 367_730,
            "drive ShiftSolo": 367_730,
            "drive SubscribeStale": 10_096,
            "sameInput ArchiveTodo": 170_663,
            "sameInput Complete": 139_153,
            "sameInput EditBirth": 59_473,
            "sameInput RestoreTodo": 92_063,
            "sameInput Revert": 31_510,
            "sameInput ShiftChain": 278_306,
            "sameInput ShiftSolo": 278_306,
            "sameInput SubscribeStale": 12_160,
            "server ArchiveMember": 155_619,
            "server BackfillCivil": 46_368,
            "server EditBirthInterrupted": 212_264,
            "server Reanchor": 135_468,
            "server RecalcApplyFinalize": 11_995,
            "server RecalcGenerate": 61_175,
            "server RecalcSeal": 80_872,
            "server RestoreMember": 58_930,
            "server WriteAnchorsRow": 220_635,
            "server WriteTimestampOnly": 181_616,
        ],
    ]
    /// Per graph and rule: the driven edges the rule owns, as "count sha256(edge numbers joined by newline)".
    static let expectedRuleEdges: [String: [String: String]] = [
        "shift": [
            "G36": "822636 4facbbb04d67cc02d638201bf9b3062283311de85483029d52d34529366d67b8",
        ],
        "shapes": [
            "G36": "111656 42fced147eb9de04d8ae7373aaca58d3449604ddb5bef0dd4f02e9fe01db02e5",
            "LC-ROW": "13423 4320d8c8aa73af30ca2c86e04e7b8f242533a2689d4f7c96531af251580e39c6",
        ],
        "recalc": [
            "G36": "1268371 d2d41a622c5563d5a847cba4384505d462d53cc022a943360861c3396fe1e743",
            "G36+LC-PROV": "18473 5782e4bf0ba8b697d8d9849bdbc7fdaffecfcad2eadb66f7d98a03f00c42778a",
            "LC-PROV": "93493 f4e74f5f15b89df16505cc2b70598e6bb0ce381989b5c7f7b6e1d629445531ec",
            "LC-ROW": "212264 2c8ad68645c3cbc5343587226bafe2def2b583602145bf7b753bd962ce4209f7",
        ],
    ]

    nonisolated static let shardCounts = ["shift": 128, "shapes": 16, "recalc": 128]
    /// Owner tier rule (as for the reminder graph replay): the unit pass replays every 16th shard of each graph. The
    /// full merge gate (scripts/local-build.sh --gate) adds an anchor pass of its own that sets
    /// TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest and replays the other shards, so the gate runs each shard once.
    nonisolated static let restOfShards = ProcessInfo.processInfo.environment["PARENTODO_ANCHOR_REPLAY"] == "rest"
    nonisolated static let shards: [String] = ["shift", "shapes", "recalc"].flatMap { cfg in
        (0..<shardCounts[cfg]!).filter { ($0 % 16 == 0) != restOfShards }.map { String(format: "%@-%03d", cfg, $0) }
    }

    static let shift = Result { try Loaded("shift") }
    static let shapes = Result { try Loaded("shapes") }
    static let recalc = Result { try Loaded("recalc") }

    static func loaded(_ cfg: String) throws -> Loaded {
        switch cfg {
        case "shift": return try shift.get()
        case "shapes": return try shapes.get()
        case "recalc": return try recalc.get()
        default: throw FormalGraphError.line(cfg)
        }
    }

    struct Loaded {
        let graph: FormalAnchorGraph
        let plan: FormalAnchorGraphPlan

        init(_ cfg: String) throws {
            graph = try FormalAnchorGraph.load(cfg)
            plan = FormalAnchorGraphPlan(graph: graph)
        }
    }

    @Test("each graph holds every edge graph.json counts, and its driven edges and rule sets are as pinned",
          arguments: ["shift", "shapes", "recalc"])
    func graphLoads(_ cfg: String) throws {
        let clock = ContinuousClock()
        let started = clock.now
        let loaded = try Self.loaded(cfg)
        let graph = loaded.graph
        let loadTime = clock.now - started
        #expect(graph.header.model == "AnchorReplay")
        #expect(graph.states.count == graph.header.counts.states)
        #expect(graph.edges.count == graph.header.counts.edges)
        var members: [String: [Int]] = [:]
        // Many edges share a source state (recalc: about 3.5M edges from 210k sources); parse each once.
        var parsed: [Int32: AnchorState] = [:]
        for group in 0..<loaded.plan.groupCount {
            for index in loaded.plan.edges(group) {
                let edge = graph.edges[index]
                let state: AnchorState
                if let known = parsed[edge.source] {
                    state = known
                } else {
                    state = try AnchorState(graph.states[Int(edge.source)])
                    parsed[edge.source] = state
                }
                if let rule = Self.knownDifferences.first(where: { $0.matches(graph.steps[Int(edge.step)], state) }) {
                    members[rule.id, default: []].append(index)
                }
            }
        }
        let rules = members.mapValues { edges -> String in
            let text = edges.sorted().map(String.init).joined(separator: "\n")
            let digest = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
            return "\(edges.count) \(digest)"
        }
        print("ANCHOR-GRAPH-SWIFT plan cfg=\(cfg) load=\(loadTime) total=\(clock.now - started) "
            + "\(loaded.plan.dispositions.sorted { $0.key < $1.key }) "
            + "rules \(rules.sorted { $0.key < $1.key })")
        #expect(loaded.plan.dispositions.values.reduce(0, +) == graph.edges.count)
        #expect(loaded.plan.dispositions == Self.expectedDispositions[cfg] ?? [:])
        #expect(rules == Self.expectedRuleEdges[cfg] ?? [:])
    }

    @Test("each shard of the anchor graphs replays edge by edge", arguments: shards)
    func replayShard(_ name: String) async throws {
        let cfg = String(name.prefix { $0 != "-" })
        guard let shard = Int(name.suffix(3)), let count = Self.shardCounts[cfg] else { throw FormalGraphError.line(name) }
        let loaded = try Self.loaded(cfg)
        let graph = loaded.graph
        let plan = loaded.plan
        let driver = try FormalAnchorGraphDriver(header: graph.header)
        let first = shard * plan.groupCount / count
        let last = (shard + 1) * plan.groupCount / count
        var census: [String: [Int]] = [:]
        var problems: [String] = []
        var compared = 0
        let clock = ContinuousClock()
        let started = clock.now
        for group in first..<last {
            let edges = plan.edges(group)
            let lead = graph.edges[edges[0]]
            let step = graph.steps[Int(lead.step)]
            let state = try AnchorState(graph.states[Int(lead.source)])
            let result: FormalAnchorGraphDriver.Result
            var withoutFloor: FormalAnchorGraphDriver.Result?
            do {
                result = try await driver.run(step, from: state)
            } catch {
                problems.append("edge \(edges[0]) \(step) from \(graph.states[Int(lead.source)]): driver threw \(error)")
                continue
            }
            for index in edges {
                let edge = graph.edges[index]
                compared += 1
                let model = graph.outcomes[Int(edge.outcome)]
                let source = edge.source == lead.source ? state : try AnchorState(graph.states[Int(edge.source)])
                let expected = try AnchorState(graph.states[Int(edge.destination)])
                var found = Self.differences(step, result, model: model, expected: expected)
                let rule = Self.knownDifferences.first { $0.matches(step, source) }
                if rule?.id == "G36", found == ["outcome:ok>past_window"] {
                    if withoutFloor == nil { withoutFloor = try await driver.shiftWithoutFloor(step, from: state) }
                    let moved = withoutFloor!
                    let decidedByT2 = Self.differences(step, moved, model: "ok", expected: expected) == ["t2.end"]
                        && (moved.todos[1]?.end ?? .max) < source.today
                    if !decidedByT2 { found.append("G36.floor") }
                }
                if rule?.id == "G36", found == ["outcome:past_window>ok"] {
                    let moved = result.todos.indices.filter { index in
                        guard let got = result.todos[index] else { return false }
                        return got.start != source.todos[index]?.start || got.end != source.todos[index]?.end
                    }
                    let decidedByT2 = moved.contains(1) && moved.allSatisfy { result.todos[$0]!.end >= source.today }
                    if !decidedByT2 { found.append("G36.floor") }
                }
                let label = rule.map { "\($0.id) " } ?? ""
                for signature in found { census["\(label)\(step.action) \(signature)", default: []].append(index) }
                let problem: String?
                switch rule {
                case _ where found.isEmpty: problem = nil
                case nil: problem = "differs from the model with no rule: \(found)"
                case let rule?:
                    problem = Set(found).isSubset(of: rule.signatures) ? nil
                        : "\(rule.id) differs in another way than the rule says: \(found)"
                }
                if let problem {
                    problems.append("edge \(index) \(step) model=\(model) from \(graph.states[Int(edge.source)]) "
                        + "to \(graph.states[Int(edge.destination)]): \(problem); Swift gave \(result)")
                }
            }
        }
        let pin = Self.pin(census)
        print("ANCHOR-GRAPH-SWIFT shard=\(name) inputs=\(last - first) edges=\(compared) problems=\(problems.count) "
            + "elapsed=\(clock.now - started)")
        print("ANCHOR-GRAPH-SWIFT pin \(name)\t\(pin)")
        for problem in problems.prefix(10) { Issue.record("\(problem)") }
        #expect(problems.isEmpty, "shard \(name): \(problems.count) edges fail")
        let pinned = try Self.pinned.get()[name]
        #expect(pinned == pin, "shard \(name): the differing edges changed. A fix? Update swift-known-differences.txt")
    }

    /// "<rule> <action> <signature>=<count>:<sha256 prefix of the sorted edge numbers>" joined by "; ", or "-".
    static func pin(_ census: [String: [Int]]) -> String {
        guard !census.isEmpty else { return "-" }
        return census.sorted { $0.key < $1.key }.map { key, edges in
            let text = edges.sorted().map(String.init).joined(separator: "\n")
            let digest = SHA256.hash(data: Data(text.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
            return "\(key)=\(edges.count):\(digest)"
        }.joined(separator: "; ")
    }

    static let pinned = Result { () throws -> [String: String] in
        guard let root = FormalGraphBundle.fixtures else { throw FormalGraphError.missingFixtures }
        let text = try String(contentsOf: root.appendingPathComponent("FormalAnchorGraph/swift-known-differences.txt"),
                              encoding: .utf8)
        var pins: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { throw FormalGraphError.line(String(line)) }
            pins[String(parts[0])] = String(parts[1])
        }
        return pins
    }

    /// Every step compares status, due, window and intent of every Todo (a restore: the window its write leaves), and an EditBirth the member fields too. A
    /// refusal of the same reason compares the Todos as well (they must not move). prev and byCascade are compared
    /// where the driver writes them (archive, restore, create); a store step keeps the model's (the store does not
    /// hold them).
    static func differences(
        _ step: AnchorStep, _ result: FormalAnchorGraphDriver.Result, model: String, expected: AnchorState
    ) -> [String] {
        if result.outcome != model { return ["outcome:\(model)>\(result.outcome)"] }
        var member: [String] = []
        if step.action == "EditBirth" {
            let want = "\(expected.civil ?? "-"),\(expected.ts),\(expected.row)"
            let got = result.member ?? "-,-,-"
            let gotParts = got.split(separator: ",", omittingEmptySubsequences: false)
            let wantParts = want.split(separator: ",", omittingEmptySubsequences: false)
            member = zip(["member.civil", "member.ts", "member.row"], zip(gotParts, wantParts))
                .compactMap { $0.1.0 == $0.1.1 ? nil : $0.0 }
        }
        let ownsHistory = ["ArchiveTodo", "RestoreTodo", "SubscribeStale"].contains(step.action)
        return member + zip(result.todos, expected.todos).enumerated().flatMap { index, pair -> [String] in
            let id = "t\(index + 1)"
            guard let got = pair.0, let want = pair.1 else { return pair.0 == pair.1 ? [] : ["\(id).presence"] }
            var fields: [String] = []
            if got.status != want.status { fields.append("\(id).status") }
            if got.due != want.due { fields.append("\(id).due") }
            if got.start != want.start { fields.append("\(id).start") }
            if got.end != want.end { fields.append("\(id).end") }
            if got.intent != want.intent { fields.append("\(id).intent") }
            if ownsHistory && got.prev != want.prev { fields.append("\(id).prev") }
            if ownsHistory && got.byCascade != want.byCascade { fields.append("\(id).byCascade") }
            return fields
        }
    }
}

/// Which edges run in Swift. Driven edges with the same Swift input (source state without its ops, and the step)
/// form one group: the first runs, all are compared.
struct FormalAnchorGraphPlan {
    static let driven: Set<String> = [
        "ShiftSolo", "ShiftChain", "Complete", "Revert", "ArchiveTodo", "RestoreTodo", "EditBirth", "SubscribeStale"
    ]

    private struct Key: Hashable {
        let state: Substring
        let step: Int32
    }

    let dispositions: [String: Int]
    let groupCount: Int
    private let starts: [Int32]
    private let members: [Int32]

    init(graph: FormalAnchorGraph) {
        var ids: [Key: Int32] = [:]
        var groupOf = [Int32](repeating: -1, count: graph.edges.count)
        var sizes: [Int32] = []
        var dispositions: [String: Int] = [:]
        for (index, edge) in graph.edges.enumerated() {
            let action = graph.steps[Int(edge.step)].action
            guard Self.driven.contains(action) else {
                dispositions["server \(action)", default: 0] += 1
                continue
            }
            let line = graph.states[Int(edge.source)]
            let key = Key(state: line[..<(line.lastIndex(of: " ") ?? line.endIndex)], step: edge.step)
            if let group = ids[key] {
                groupOf[index] = group
                sizes[Int(group)] += 1
                dispositions["sameInput \(action)", default: 0] += 1
            } else {
                let group = Int32(sizes.count)
                ids[key] = group
                groupOf[index] = group
                sizes.append(1)
                dispositions["drive \(action)", default: 0] += 1
            }
        }
        var starts = [Int32](repeating: 0, count: sizes.count + 1)
        for (group, size) in sizes.enumerated() { starts[group + 1] = starts[group] + size }
        var next = Array(starts.dropLast())
        var members = [Int32](repeating: 0, count: Int(starts.last ?? 0))
        for (index, group) in groupOf.enumerated() where group >= 0 {
            members[Int(next[Int(group)])] = Int32(index)
            next[Int(group)] += 1
        }
        self.dispositions = dispositions
        groupCount = sizes.count
        self.starts = starts
        self.members = members
    }

    func edges(_ group: Int) -> [Int] {
        members[Int(starts[group])..<Int(starts[group + 1])].map(Int.init)
    }
}
