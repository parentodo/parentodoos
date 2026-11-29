import Foundation
import Testing
@testable import Parentodo

/// Replays every edge of the M-SYNC sync graphs (Fixtures/FormalSyncGraph, exported from the landed cfgs, FIX = {"Q09", "LC5", "LC5e", "OT"}, plus LC5g for Deactivate)
/// through the real FamilyDataStore, TodoRepository and lifecycle API client (FormalSyncGraphDriver). A state can
/// hold a suspended call, which no loader can rebuild from data, so each edge replays a path to its source from the
/// initial state through the code, then the edge, and every step on the way is compared (design-msync-v2 section
/// 6.2). FormalSyncGraphPlan says which edges are driven. A server edge's wire reply is fed here and asserted against
/// the real callable by functions/test/formal-sync-graph-replay.test.js, so a disagreement fails one of the two.
@Suite("Formal sync graph replay through the real store and repository", .serialized)
@MainActor
struct FormalSyncGraphReplayTests {
    /// Shards per scenario, about equal in cost (steps driven plus a store setup per device), each well inside the
    /// test plan's 300 s allowance (Parentodo.xctestplan, defaultTestExecutionTimeAllowance).
    nonisolated static let shardCounts = [
        "ShiftOnly": 64, "ToggleOnly": 2600, "ScopeChange": 1100, "MissedShift": 2600, "Reorder": 200, "Deactivate": 176
    ]

    nonisolated static let shards: [FormalSyncShard] = FormalSyncGraph.scenarios.flatMap { scenario in
        let count = shardCounts[scenario] ?? 1
        return (0..<count).map { FormalSyncShard(scenario: scenario, index: $0, count: count) }
    }

    /// Per scenario: edges by disposition. They follow from the fixtures alone, so a change means the graph or a rule
    /// now covers other edges.
    static let expectedDispositions: [String: [String: Int]] = [
        "ShiftOnly": ["drive": 19186],
        "ToggleOnly": ["drive": 702_052],
        "ScopeChange": ["drive": 214_009],
        "MissedShift": ["drive": 319_616],
        "Reorder": ["drive": 65708],
        "Deactivate": ["drive": 106_000]
    ]

    /// Tiers. FORMAL_SYNC_GRAPH_REPLAY in the test runner's environment (xcodebuild:
    /// TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY) picks the shards:
    /// - unset (the unit pass): every 256th shard of each graph;
    /// - sample (the gate's replay row, scripts/build/replay-suites.txt): every 64th shard of each graph and every 4th
    ///   of ShiftOnly, at the offset FORMAL_SYNC_REPLAY_SEED picks (sampleOffset; 0 with no seed). The gate passes the
    ///   run's input digest, so a tree with other inputs samples other shards;
    /// - 1 (a separate long job): every shard. FORMAL_SYNC_REPLAY_PART=k/n keeps the shards whose place in `shards`
    ///   is k-1 modulo n, so n machines split the full run; FORMAL_SYNC_REPLAY_ONLY keeps the shards whose name
    ///   contains it ("Reorder", "ShiftOnly 3/64").
    /// A shard outside the tier returns at once. Bad values, or a selection that runs no shard, fail every shard, so a
    /// mistyped run cannot pass having driven nothing.
    nonisolated static let tier = setting("FORMAL_SYNC_GRAPH_REPLAY")
    nonisolated static let only = setting("FORMAL_SYNC_REPLAY_ONLY")
    nonisolated static let partText = setting("FORMAL_SYNC_REPLAY_PART")
    nonisolated static let seed = setting("FORMAL_SYNC_REPLAY_SEED")
    nonisolated static let part: (index: Int, count: Int)? = {
        let fields = (partText ?? "").split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
        guard fields.count == 2, let k = fields[0], let n = fields[1], n > 0, (1...n).contains(k) else { return nil }
        return (k - 1, n)
    }()

    nonisolated static let configurationProblems: [String] = {
        var problems: [String] = []
        if let tier, !["sample", "1"].contains(tier) {
            problems.append("FORMAL_SYNC_GRAPH_REPLAY=\(tier): use sample or 1, or leave it unset for the unit tier")
        }
        if let partText, part == nil || tier != "1" {
            problems.append("FORMAL_SYNC_REPLAY_PART=\(partText): use k/n with 1 <= k <= n, with FORMAL_SYNC_GRAPH_REPLAY=1")
        }
        if let seed, tier != "sample" {
            problems.append("FORMAL_SYNC_REPLAY_SEED=\(seed): a seed picks the sample's shards, so use it with FORMAL_SYNC_GRAPH_REPLAY=sample")
        }
        if problems.isEmpty, !shards.contains(where: selected) {
            problems.append("FORMAL_SYNC_REPLAY_ONLY=\(only ?? "") with tier \(tier ?? "unit") selects no shard")
        }
        return problems
    }()

    nonisolated private static func setting(_ name: String) -> String? {
        ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : $0 }
    }

    nonisolated static func selected(_ shard: FormalSyncShard) -> Bool {
        runs(shard) && (only.map { shard.testDescription.contains($0) } ?? true)
    }

    nonisolated static func runs(_ shard: FormalSyncShard) -> Bool {
        switch tier {
        case "1":
            guard let part else { return true }
            let place = shards.firstIndex { $0.scenario == shard.scenario && $0.index == shard.index } ?? 0
            return place % part.count == part.index
        case "sample": return inSample(shard)
        default: return shard.index % 256 == 0
        }
    }

    nonisolated static func inSample(_ shard: FormalSyncShard) -> Bool {
        inSample(shard, seed: seed)
    }

    nonisolated static func inSample(_ shard: FormalSyncShard, seed: String?) -> Bool {
        shard.index % sampleStride(shard.scenario) == sampleOffset(shard.scenario, seed: seed)
    }

    nonisolated static func sampleStride(_ scenario: String) -> Int {
        scenario == "ShiftOnly" ? 4 : 64
    }

    /// FNV-1a of "<seed> <scenario>" modulo the graph's stride; 0 with no seed.
    nonisolated static func sampleOffset(_ scenario: String, seed: String?) -> Int {
        guard let seed else { return 0 }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(seed) \(scenario)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return Int(hash % UInt64(sampleStride(scenario)))
    }

    static func ranges(_ graph: FormalSyncGraph, _ plan: FormalSyncGraphPlan) -> [Range<Int>] {
        let setup = 15 * graph.header.constants.devices.count
        return FormalSyncShard.ranges(edges: graph.edges.count, count: shardCounts[graph.name] ?? 1) { edge in
            plan.dispositions[edge] == .modelOnly ? 0 : plan.cost(of: edge, in: graph) + setup
        }
    }

    @Test("the fed shift reply decodes to the Todo the listener decodes from the same document")
    func fedReplyMatchesListenerRow() throws {
        let row = FormalSyncRow(start: 3, status: "pending", rev: 7)
        let path = FormalSyncClock.todoPath("t1")
        var document = FormalSyncClock.todoDocument("t1", rank: 1, row: row)
        document["shift_intent"] = ["kind": "relativeOffset", "offset": ["year": 0, "month": 0, "week_of_year": 0, "day": 4]]
        document["anchor_offset"] = ["year": 0, "month": 0, "week_of_year": 0, "day": 4]
        document["updated_by"] = FormalSyncClock.memberId("u1")
        let reply = FormalSyncGraphDriver.reply("200 ok t1,3,pending,7", documents: [path: document], rev: 7)
        #expect(reply.status == 200)
        #expect(reply.problems.isEmpty)
        let data = try JSONSerialization.data(withJSONObject: reply.json)
        let receipts = try TodoLifecycleResponseDecoder.committedReceipts(from: data, snapshotKey: "updatedTodos")
        let listened = TodoRepository().projectedTodos(documents: [("t1", document)], activeGenerationBySubscription: [:])
        #expect(receipts.first?.todos == listened, "applyCommitted and the reapply compare whole Todos")
        #expect(listened.map(FormalSyncClock.row) == [row])
    }

    @Test("a fresh driver sees nothing of the edge before it")
    func driversShareNoState() async throws {
        let graph = try FormalSyncGraph.shared("ShiftOnly")
        let plan = try FormalSyncGraphPlan.shared(graph)
        guard let canary = graph.edges.indices.first(where: {
            plan.dispositions[$0] == .drive && graph.edges[$0].outcome.hasPrefix("200 ok")
                && graph.edges[$0].action.hasSuffix("keep")
        }) else { throw FormalSyncGraphError.line("no accepted shift edge in ShiftOnly") }
        let initial = try FormalSyncState(line: graph.states[graph.header.initialState])
        let first = FormalSyncGraphDriver(graph: graph)
        try await first.setUp(initial)
        for step in plan.path(to: graph.edges[canary].source, in: graph) + [canary] {
            let edge = graph.edges[step]
            let found = try await first.run(
                edge, from: try FormalSyncState(line: graph.states[edge.source]),
                to: try FormalSyncState(line: graph.states[edge.destination])
            )
            #expect(found.isEmpty, "\(found)")
        }
        let moved = try FormalSyncState(line: graph.states[graph.edges[canary].destination])
        #expect(moved.server != initial.server, "the canary edge moved a Todo on its server")
        let second = FormalSyncGraphDriver(graph: graph)
        try await second.setUp(initial)
        #expect(second.differences(initial).isEmpty)
        #expect(first.differences(moved).isEmpty, "setting up the second driver changed nothing of the first")
        #expect(second.server !== first.server)
        #expect(Set(second.devices.values.map(\.host)).isDisjoint(with: first.devices.values.map(\.host)))
        #expect(Set(second.devices.values.map(\.ledgerSuite)).isDisjoint(with: first.devices.values.map(\.ledgerSuite)))
        #expect(second.devices.values.allSatisfy { $0.ledger.entries.isEmpty }, "a fresh driver's devices have ended no op")
        await first.tearDown()
        await second.tearDown()
    }

    @Test("settle waits for the ack that ends a drain pass to commit, however many yields its awaits take")
    func settleWaitsForTheAckCommit() async throws {
        let graph = try FormalSyncGraph.shared("ShiftOnly")
        let plan = try FormalSyncGraphPlan.shared(graph)
        guard let ack = try graph.edges.indices.first(where: { index in
            let edge = graph.edges[index]
            guard plan.dispositions[index] == .drive, edge.action.hasPrefix("Ack"),
                  edge.action.hasSuffix("drain ok") else { return false }
            let target = try FormalSyncState(line: graph.states[edge.destination])
            guard let model = target.devices[String(edge.words[1])] else { return false }
            return !FormalSyncGraphDriver.drainView(model.drain, state: target).run
        }) else { throw FormalSyncGraphError.line("no driven drain ack that ends the pass in ShiftOnly") }
        let driver = FormalSyncGraphDriver(graph: graph)
        try await driver.setUp(try FormalSyncState(line: graph.states[graph.header.initialState]))
        for step in plan.path(to: graph.edges[ack].source, in: graph) + [ack] {
            let edge = graph.edges[step]
            if step == ack {
                driver.devices[String(edge.words[1])]?.storage.transactionHook = { @MainActor kind in
                    guard case .acknowledgement = kind else { return }
                    for _ in 0..<16 { await Task.yield() }
                }
            }
            let found = try await driver.run(
                edge, from: try FormalSyncState(line: graph.states[edge.source]),
                to: try FormalSyncState(line: graph.states[edge.destination])
            )
            #expect(found.isEmpty, "edge \(step) \(edge.action): \(found)")
        }
        await driver.tearDown()
    }

    /// A loaded or cold host can hold the code of one step off the CPU for seconds (a gate sample run beside other passes
    /// failed four ShiftOnly shards and two other tests in its first two minutes with "d1.holds [] want [...]", the
    /// settle deadline's own message). The ack transaction here takes 3 s of work off the main actor, past the old 2 s
    /// deadline.
    @Test("settle waits out a host that stalls the code of a step for longer than 2 s")
    func settleWaitsOutASlowHost() async throws {
        let graph = try FormalSyncGraph.shared("ShiftOnly")
        let plan = try FormalSyncGraphPlan.shared(graph)
        guard let ack = graph.edges.indices.first(where: { index in
            plan.dispositions[index] == .drive && graph.edges[index].action.hasPrefix("Ack")
                && graph.edges[index].action.hasSuffix("drain ok")
        }) else { throw FormalSyncGraphError.line("no driven drain ack in ShiftOnly") }
        let driver = FormalSyncGraphDriver(graph: graph)
        try await driver.setUp(try FormalSyncState(line: graph.states[graph.header.initialState]))
        for step in plan.path(to: graph.edges[ack].source, in: graph) + [ack] {
            let edge = graph.edges[step]
            if step == ack {
                driver.devices[String(edge.words[1])]?.storage.transactionHook = { @MainActor kind in
                    guard case .acknowledgement = kind else { return }
                    // Work off the main actor that takes 3 s of wall time, so settle keeps polling while the ack is
                    // still on its way, as on a loaded host.
                    await Task.detached {
                        let clock = ContinuousClock()
                        let end = clock.now + .seconds(3) // bound-ok: the stall this pin injects, not a wait: it must exceed the old 2 s settle bound and stay under settleDeadline (60 s)
                        while clock.now < end {}
                    }.value
                }
            }
            let found = try await driver.run(
                edge, from: try FormalSyncState(line: graph.states[edge.source]),
                to: try FormalSyncState(line: graph.states[edge.destination])
            )
            #expect(found.isEmpty, "edge \(step) \(edge.action): \(found)")
        }
        await driver.tearDown()
    }

    /// A wait that reaches the deadline is a difference even when the holds match in its last samples: a step whose
    /// code flaps between holds must not pass as settled.
    @Test("a settle wait that reaches its deadline reports a difference, also when the holds match at the end")
    func settleDeadlineIsADifference() async throws {
        let graph = try FormalSyncGraph.shared("ShiftOnly")
        let initial = try FormalSyncState(line: graph.states[graph.header.initialState])
        let driver = FormalSyncGraphDriver(graph: graph)
        try await driver.setUp(initial)
        #expect(await driver.settle(initial).isEmpty, "the initial state settles")
        let found = await driver.settle(initial, within: .seconds(0)) // bound-ok: drives the deadline path of settle itself
        #expect(driver.deadlineHits == 1)
        #expect(!found.isEmpty, "a wait that reached the deadline returned no difference")
        await driver.tearDown()
    }

    /// Deactivate is the one graph where a parent leaves, so only its cfg sets LC5g (a departed parent gets the op docs it
    /// wrote); the fake storage's Rules (FormalSyncReplayDevice) apply that get.
    static func landedFix(_ scenario: String) -> [String] {
        scenario == "Deactivate" ? ["Q09", "LC5", "LC5e", "OT", "LC5g"] : ["Q09", "LC5", "LC5e", "OT"]
    }

    @Test("each sync graph loads with the counts its graph.json gives", arguments: FormalSyncGraph.scenarios)
    func graphLoads(_ scenario: String) throws {
        let graph = try FormalSyncGraph.shared(scenario)
        #expect(graph.header.scenario == FormalSyncGraph.modelScenario[scenario, default: scenario])
        #expect(graph.header.constants.fix == Self.landedFix(scenario), "the replay drives the code of the fixes its landed cfg sets; a landed fix extends it")
        #expect(graph.states.count == graph.header.counts.states)
        #expect(graph.edges.count == graph.header.counts.edges)
        #expect(graph.depth.max() == graph.header.counts.maxDepth)
        #expect(graph.witnessEdge.filter { $0 == nil }.count == 1)
    }

    @Test("each sync graph's plan names every edge it does not drive", arguments: FormalSyncGraph.scenarios)
    func planCounts(_ scenario: String) throws {
        let graph = try FormalSyncGraph.shared(scenario)
        let plan = try FormalSyncGraphPlan.shared(graph)
        var counts: [String: Int] = [:]
        for disposition in plan.dispositions {
            switch disposition {
            case .drive: counts["drive", default: 0] += 1
            case .rule(let id): counts[id, default: 0] += 1
            case .modelOnly: counts["modelOnly", default: 0] += 1
            }
        }
        let ranges = Self.ranges(graph, plan)
        print("SYNC-GRAPH-SWIFT-PLAN \(scenario) \(counts.sorted { $0.key < $1.key }) maxDepth \(plan.depth.max() ?? 0)")
        #expect(ranges.map(\.count).reduce(0, +) == graph.edges.count, "the shards cover every edge once")
        #expect(zip(ranges, ranges.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        #expect(counts == Self.expectedDispositions[scenario])
    }

    @Test("every unit and sample shard that drives a rule edge has a pinned rule census", arguments: FormalSyncGraph.scenarios)
    func ruleCensusPinned(_ scenario: String) throws {
        let graph = try FormalSyncGraph.shared(scenario)
        let plan = try FormalSyncGraphPlan.shared(graph)
        let pinned = try FormalSyncRuleCensus.pinned()
        for (index, range) in Self.ranges(graph, plan).enumerated() {
            let shard = FormalSyncShard(scenario: scenario, index: index, count: Self.shardCounts[scenario] ?? 1)
            let ruleEdges = range.filter { if case .rule = plan.dispositions[$0] { true } else { false } }.count
            guard ruleEdges > 0, Self.inSample(shard) else { continue }
            let census = pinned[shard.testDescription] ?? [:]
            #expect(census.values.reduce(0, +) == ruleEdges, "\(shard.testDescription) has \(ruleEdges) rule edges, pinned \(census)")
        }
    }

    @Test("the replay's tier, part and filter select shards that exist")
    func configurationSelectsShards() {
        #expect(Self.configurationProblems.isEmpty, "\(Self.configurationProblems)")
        if Self.tier == "sample" {
            let offsets = FormalSyncGraph.scenarios.map { "\($0) \(Self.sampleOffset($0, seed: Self.seed))/\(Self.sampleStride($0))" }
            let picked = Self.shards.filter(Self.selected).map { "\($0.scenario) \($0.index + 1)/\($0.count)" }
            print("SYNC-GRAPH-SWIFT-SAMPLE seed \(Self.seed ?? "none") offsets \(offsets.joined(separator: ", ")) shards \(picked.joined(separator: ", "))")
        }
    }

    @Test("a sample seed rotates the sample: no seed is offset 0, every offset of every graph is some seed's, and the size holds")
    func sampleSeedRotates() {
        for scenario in FormalSyncGraph.scenarios {
            let stride = Self.sampleStride(scenario)
            let count = Self.shardCounts[scenario] ?? 1
            #expect(Self.sampleOffset(scenario, seed: nil) == 0)
            let offsets = Set((0..<4096).map { Self.sampleOffset(scenario, seed: String($0, radix: 16)) })
            #expect(offsets == Set(0..<stride), "\(scenario): \(offsets.count) of \(stride) offsets")
            for seed in ["a1", "ffff", "0123456789abcdef0123456789abcdef01234567"] {
                let picked = (0..<count).filter { Self.inSample(FormalSyncShard(scenario: scenario, index: $0, count: count), seed: seed) }
                #expect(picked.count == count / stride || picked.count == count / stride + 1, "\(scenario) \(seed): \(picked.count)")
            }
        }
    }

    @Test("each shard of the sync graphs replays edge by edge", arguments: shards)
    func replayShard(_ shard: FormalSyncShard) async throws {
        try #require(Self.configurationProblems.isEmpty, "\(Self.configurationProblems)")
        guard Self.selected(shard) else { return }
        let graph = try FormalSyncGraph.shared(shard.scenario)
        let plan = try FormalSyncGraphPlan.shared(graph)
        var states: [Int: FormalSyncState] = [:]
        func state(_ index: Int) throws -> FormalSyncState {
            if let state = states[index] { return state }
            let state = try FormalSyncState(line: graph.states[index])
            states[index] = state
            return state
        }
        let initial = try state(graph.header.initialState)
        var failing: [Int: String] = [:]
        var census: [String: Int] = [:]
        var steps = 0
        var slowEdges = 0
        let clock = ContinuousClock()
        let started = clock.now
        let edges = Self.ranges(graph, plan)[shard.index]
        for edge in edges {
            guard plan.dispositions[edge] != .modelOnly else {
                census["modelOnly", default: 0] += 1
                continue
            }
            let path = plan.path(to: graph.edges[edge].source, in: graph) + [edge]
            guard path.allSatisfy({ failing[$0] == nil }) else {
                census["after a failing edge", default: 0] += 1
                continue
            }
            let driver = FormalSyncGraphDriver(graph: graph)
            try await driver.setUp(initial)
            for step in path {
                let modelEdge = graph.edges[step]
                let found = try await driver.run(modelEdge, from: state(modelEdge.source), to: state(modelEdge.destination))
                steps += 1
                if case .rule(let id) = plan.dispositions[step] {
                    let device = modelEdge.words.count > 1 ? String(modelEdge.words[1]) : ""
                    let rule = FormalSyncGraphPlan.rules.first { $0.id == id }
                    let outside = found.filter { !Self.ruleAllows(rule, device: device, $0) }
                    census["\(id) \(found.isEmpty ? "hidden" : "differs")", default: 0] += 1
                    if !outside.isEmpty { Self.report(&failing, step, Self.describe(step, modelEdge, outside)) }
                    break
                }
                guard found.isEmpty else {
                    Self.report(&failing, step, Self.describe(step, modelEdge, found))
                    break
                }
                if step == edge { census["drive", default: 0] += 1 }
            }
            await driver.tearDown()
            if driver.deadlineHits > 0 { slowEdges += 1 }
            if slowEdges == Self.slowEdgeLimit {
                census["not driven: \(Self.slowEdgeLimit) edges hit the settle deadline", default: 0] += edges.upperBound - edge - 1
                break
            }
        }
        let elapsed = (clock.now - started).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        print("SYNC-GRAPH-SWIFT \(shard.testDescription) edges \(edges.count) steps \(steps) failing \(failing.count) "
            + "seconds \(String(format: "%.1f", seconds)) \(census.sorted { $0.key < $1.key })")
        fflush(stdout)
        #expect(slowEdges < Self.slowEdgeLimit, "the shard stopped after \(slowEdges) edges waited out the settle deadline")
        #expect(failing.isEmpty, "\(failing.count) edges differ, first: \(failing.sorted { $0.key < $1.key }.prefix(3).map(\.value))")
        #expect(steps > 0 || edges.allSatisfy { plan.dispositions[$0] == .modelOnly }, "the shard drove no edge")
        let rules = census.filter { $0.key.hasSuffix(" hidden") || $0.key.hasSuffix(" differs") }
        if let folder = Self.recordDir {
            try FormalSyncRuleCensus.record(rules, shard: shard.testDescription, in: folder)
        } else if failing.isEmpty, let pinned = try FormalSyncRuleCensus.pinned()[shard.testDescription] {
            #expect(rules == pinned, "the rule edges that hide or differ moved; rerun with FORMAL_SYNC_RECORD_DIR")
        }
    }

    /// A shard stops after this many edges whose replay waited out settleDeadline: each costs 60 s, and a dozen would
    /// pass the test plan's 300 s allowance, which kills the run before it prints a difference.
    static let slowEdgeLimit = 2

    /// Prints each difference as it is found and flushes it, so the lines outlive a run the allowance kills.
    private static func report(_ failing: inout [Int: String], _ step: Int, _ text: String) {
        failing[step] = text
        print("SYNC-GRAPH-SWIFT-DIFF \(text)")
        fflush(stdout)
    }

    nonisolated static func ruleAllows(_ rule: FormalSyncGraphPlan.Rule?, device: String, _ difference: String) -> Bool {
        guard let rule, difference.hasPrefix("\(device).") else { return false }
        let field = difference.dropFirst(device.count + 1)
        return rule.signatures.contains { field.hasPrefix($0) }
    }

    private static func describe(_ index: Int, _ edge: FormalSyncGraph.Edge, _ found: [String]) -> String {
        "edge \(index) \(edge.source)|\(edge.action)|\(edge.outcome)|\(edge.destination): \(found.joined(separator: "; "))"
    }
}

extension FormalSyncShard: CustomTestStringConvertible {
    var testDescription: String { "\(scenario) \(index + 1)/\(count)" }
}
