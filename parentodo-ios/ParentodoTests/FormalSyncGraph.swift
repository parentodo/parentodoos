import CryptoKit
import Foundation

/// One M-SYNC sync graph (Fixtures/FormalSyncGraph/<scenario>), exported from its landed cfg by
/// .agents/skills/formal-sync-scheduler/export-sync-graph.sh: every state, every edge, and each state's witness
/// path (the shortest path from the initial state, ties broken by edge text). Tables are raw deflate, one line
/// per state or edge, checked against the sha256 in graph.json.
struct FormalSyncGraph: Sendable {
    struct Header: Decodable, Sendable {
        struct Counts: Decodable, Sendable {
            let states: Int
            let edges: Int
            let maxDepth: Int
        }

        struct Constants: Decodable, Sendable {
            let devices: [String: String]
            let fix: [String]
            let initStart: [String: Int]
            let initStatus: [String: String]
            let today0: Int
            let todos: [String: Int]
            let script: [String: [ScriptEntry]]
        }

        struct ScriptEntry: Decodable, Sendable {
            let kind: String
            let todo: String
            let delta: Int
        }

        let scenario: String
        let initialState: Int
        let constants: Constants
        let counts: Counts
        let sha256: [String: String]
    }

    /// "source|Action device path choice|outcome|destination".
    struct Edge: Sendable {
        let source: Int
        let action: Substring
        let outcome: Substring
        let destination: Int

        var words: [Substring] { action.split(separator: " ", omittingEmptySubsequences: false) }
    }

    /// Fixture directories. A directory names its graph; the header's scenario is the cfg's Scenario constant.
    static let scenarios = ["ShiftOnly", "ToggleOnly", "ScopeChange", "MissedShift", "Reorder", "Deactivate"]

    /// The header scenario of each directory whose landed cfg runs another scenario's script (landed/Deactivate.cfg
    /// is ShiftOnly plus one Deactivate step).
    static let modelScenario = ["Deactivate": "ShiftOnly"]

    /// The fixture directory this graph was loaded from; plans, shards and fixture entries are keyed by it.
    let name: String

    let header: Header
    let states: [Substring]
    let edges: [Edge]
    let edgesBySource: [Int: Range<Int>]
    let depth: [Int]
    let witnessEdge: [Int?]

    @MainActor private static var loaded: [String: FormalSyncGraph] = [:]

    @MainActor
    static func shared(_ scenario: String) throws -> FormalSyncGraph {
        if let graph = loaded[scenario] { return graph }
        let graph = try load(scenario)
        loaded[scenario] = graph
        return graph
    }

    static func load(_ scenario: String) throws -> FormalSyncGraph {
        guard let folder = FormalSyncGraphBundle.folder?.appendingPathComponent(scenario, isDirectory: true) else {
            throw FormalSyncGraphError.missingFixtures
        }
        let header = try JSONDecoder().decode(
            Header.self, from: Data(contentsOf: folder.appendingPathComponent("graph.json"))
        )
        let states = try table("states", in: folder, header: header)
        let edges = try table("edges", in: folder, header: header).map(parseEdge)
        var bySource: [Int: Range<Int>] = [:]
        var first = 0
        for index in edges.indices where index + 1 == edges.count || edges[index + 1].source != edges[index].source {
            bySource[edges[index].source] = first..<(index + 1)
            first = index + 1
        }
        let witness = try table("witness", in: folder, header: header)
        guard witness.count == states.count else { throw FormalSyncGraphError.line("witness count \(witness.count)") }
        var depth = [Int](repeating: 0, count: states.count)
        var witnessEdge = [Int?](repeating: nil, count: states.count)
        for (state, line) in witness.enumerated() {
            let fields = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, let level = Int(fields[0]) else { throw FormalSyncGraphError.line(String(line)) }
            depth[state] = level
            guard let parent = Int(fields[1]) else { continue }
            guard let range = bySource[parent],
                  let edge = range.first(where: { edges[$0].action == fields[2] && edges[$0].destination == state })
            else { throw FormalSyncGraphError.line("no witness edge for state \(state): \(line)") }
            witnessEdge[state] = edge
        }
        return FormalSyncGraph(
            name: scenario, header: header, states: states, edges: edges, edgesBySource: bySource, depth: depth,
            witnessEdge: witnessEdge
        )
    }

    private static func table(_ name: String, in folder: URL, header: Header) throws -> [Substring] {
        let packed = try Data(contentsOf: folder.appendingPathComponent("\(name).txt.deflate"))
        let data = try (packed as NSData).decompressed(using: .zlib) as Data
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == header.sha256[name] else { throw FormalSyncGraphError.digest(name) }
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
    }

    private static func parseEdge(_ line: Substring) throws -> Edge {
        let fields = line.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 4, let source = Int(fields[0]), let destination = Int(fields[3]) else {
            throw FormalSyncGraphError.line(String(line))
        }
        return Edge(source: source, action: fields[1], outcome: fields[2], destination: destination)
    }
}

struct FormalSyncShard: Sendable {
    let scenario: String
    let index: Int
    let count: Int

    static func ranges(edges: Int, count: Int, cost: (Int) -> Int) -> [Range<Int>] {
        let total = (0..<edges).reduce(0) { $0 + cost($1) }
        var ranges: [Range<Int>] = []
        var first = 0
        var running = 0
        for edge in 0..<edges {
            running += cost(edge)
            if running * count >= total * (ranges.count + 1), ranges.count < count - 1 {
                ranges.append(first..<(edge + 1))
                first = edge + 1
            }
        }
        while ranges.count < count {
            ranges.append(first..<edges)
            first = edges
        }
        return ranges
    }
}

private final class FormalSyncGraphBundleToken {}

enum FormalSyncGraphBundle {
    static var folder: URL? {
        Bundle(for: FormalSyncGraphBundleToken.self).url(forResource: "Fixtures", withExtension: nil)?
            .appendingPathComponent("FormalSyncGraph", isDirectory: true)
    }
}

enum FormalSyncGraphError: Error, CustomStringConvertible {
    case missingFixtures
    case digest(String)
    case line(String)
    case unsupported(String)

    var description: String {
        switch self {
        case .missingFixtures: return "Fixtures/FormalSyncGraph is not in the ParentodoTests bundle; see project.yml"
        case .digest(let name): return "\(name).txt does not match the sha256 in graph.json"
        case .line(let text): return "graph line out of contract: \(text)"
        case .unsupported(let text): return "the driver has no step for: \(text)"
        }
    }
}
