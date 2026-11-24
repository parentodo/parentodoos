import Foundation
@testable import Parentodo

/// The walk-cover fixtures of the landed state graphs in Fixtures/FormalReconcilerGraph
/// (.agents/skills/formal-scheduler/export-graph.sh). Per graph, three raw-DEFLATE tables:
///   states: "<id>\t<json>"  the projection of a settled state and the gate each pass waits at
///   edges:  "<id>\t<source>\t<action json>\t<result ids>\t<refusal: k keep, t seen, f cleared, r reset>\t<link 0|1>"
///   walks:  "<id>\t<initial state>\t<world json>\t<edge ids>"
/// A walk starts in an initial state; every edge but its last has exactly one result.
enum FormalReconcilerGraphCatalog {
    static let graphs = ["GraphRace", "GraphSession", "GraphPermission", "GraphRefresh"]
    static let shardCount = 256

    /// Every shard when FSCHED_GRAPH_SHARDS=all; otherwise one in 16, the residue FSCHED_GRAPH_ROTATION (default 0).
    static let selectedShards: [Int] = {
        let env = ProcessInfo.processInfo.environment
        if env["FSCHED_GRAPH_SHARDS"] == "all" { return Array(0..<shardCount) }
        let rotation = (Int(env["FSCHED_GRAPH_ROTATION"] ?? "") ?? 0) % 16
        return Array(stride(from: rotation, to: shardCount, by: 16))
    }()

    struct Walk {
        let graph: Int
        let id: Int
        let world: [AbstractValue]
        let edges: [Int]
        /// The initial state is a background launch: its OS queue holds the previous process's requests.
        let background: Bool
    }

    struct Graph {
        let name: String
        let states: [Substring]
        let edges: [[Substring]]
    }

    private final class BundleToken {}

    private struct StateRecord: Decodable {
        struct Request: Decodable {
            let id: String
            let body: [String]
            let day: Int
            let session: Int
        }
        let live: [Request]
        let claims: [String]
        let gates: [String]
        let debounceArmed: Bool
        let completedPasses: Int
        let passGates: [String: String]
    }

    /// All graphs and walks, loaded once per test process.
    static let loaded: Result<(graphs: [Graph], walks: [Walk]), Error> = Result {
        guard let root = Bundle(for: BundleToken.self).url(forResource: "Fixtures", withExtension: nil)?
            .appendingPathComponent("FormalReconcilerGraph", isDirectory: true) else {
            throw ReplayFailure(description: "Fixtures/FormalReconcilerGraph is not in the test bundle")
        }
        func table(_ name: String) throws -> [Substring] {
            let packed = try Data(contentsOf: root.appendingPathComponent("\(name).txt.deflate"))
            let text = String(decoding: try (packed as NSData).decompressed(using: .zlib) as Data, as: UTF8.self)
            return text.split(separator: "\n", omittingEmptySubsequences: true)
        }
        var graphs: [Graph] = []
        var walks: [Walk] = []
        for (index, name) in Self.graphs.enumerated() {
            let states = try table("\(name).states").map { $0.split(separator: "\t", maxSplits: 1)[1] }
            let edges = try table("\(name).edges").map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
            graphs.append(Graph(name: name, states: states, edges: edges))
            for line in try table("\(name).walks") {
                let fields = line.split(separator: "\t")
                let world = try JSONDecoder().decode([String].self, from: Data(fields[2].utf8))
                guard let initial = Int(fields[1]), states.indices.contains(initial) else {
                    throw ReplayFailure(description: "\(name) walk \(fields[0]): no initial state \(fields[1])")
                }
                let initialRecord = try JSONDecoder().decode(StateRecord.self, from: Data(states[initial].utf8))
                walks.append(Walk(
                    graph: index,
                    id: Int(fields[0]) ?? -1,
                    world: try world.map(FormalReconcilerTraceCatalog.value),
                    edges: fields[3].split(separator: ",").compactMap { Int($0) },
                    background: !initialRecord.live.isEmpty
                ))
            }
        }
        return (graphs, walks)
    }

    static func walks(inShard shard: Int) throws -> [Walk] {
        let all = try loaded.get().walks
        return Array(all[shard * all.count / shardCount ..< (shard + 1) * all.count / shardCount])
    }

    /// The walk as driver branches: one per result of its last edge (the others have one result each).
    static func branches(of walk: Walk) throws -> [SeedTrace] {
        let graph = try loaded.get().graphs[walk.graph]
        var steps: [SeedStep] = []
        var deniedSeen = false
        var links = 0
        var finals: [SeedStep] = []
        for (position, edgeID) in walk.edges.enumerated() {
            let fields = graph.edges[edgeID]
            let action = try JSONDecoder().decode(FormalReconcilerTraceCatalog.Action.self, from: Data(fields[2].utf8))
                .seedAction()
            switch fields[4] {
            case "t": deniedSeen = true
            case "f", "r": deniedSeen = false
            default: break
            }
            links += Int(fields[5]) ?? 0
            let results = fields[3].split(separator: ",").compactMap { Int($0) }
            let made = try results.map { try step(action, state: graph.states[$0], deniedSeen: deniedSeen, links: links) }
            if position == walk.edges.count - 1 {
                finals = made
            } else {
                guard made.count == 1 else {
                    throw ReplayFailure(description: "\(graph.name) walk \(walk.id): edge \(edgeID) has \(made.count) results before the end")
                }
                steps.append(made[0])
            }
        }
        return finals.map {
            SeedTrace(name: "\(graph.name) walk \(walk.id)", world: walk.world, steps: steps + [$0], background: walk.background)
        }
    }

    private static func step(_ action: SeedAction, state: Substring, deniedSeen: Bool, links: Int) throws -> SeedStep {
        let record = try JSONDecoder().decode(StateRecord.self, from: Data(state.utf8))
        return SeedStep(
            action,
            expect: SeedProjection(
                live: record.live.map { AbstractRequest(id: $0.id, body: $0.body, day: $0.day, session: $0.session) },
                claims: record.claims,
                gates: record.gates,
                debounceArmed: record.debounceArmed,
                completedPasses: record.completedPasses,
                deniedSeen: deniedSeen,
                links: links
            ),
            passGates: Dictionary(uniqueKeysWithValues: record.passGates.compactMap { key, gate in
                Int(key).map { ($0, gate) }
            })
        )
    }
}
