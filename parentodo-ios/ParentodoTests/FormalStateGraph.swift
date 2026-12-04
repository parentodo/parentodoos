import CryptoKit
import Foundation
@testable import Parentodo

/// The core pass's state graph: every state FuzzyDateScheduler reaches within StateGraph.cfg's bounds and every
/// action it enables there, with the model's successor or refusal. Exported to Fixtures/FormalStateGraph by
/// .agents/skills/formal-date-scheduler/export-state-graph.sh; graph.json documents the line format.
struct FormalGraphTodo: Hashable, CustomStringConvertible {
    enum Intent: Hashable {
        case relativeOffset(Int)
        case pinned(Int, Int)
    }

    let start: Int
    let end: Int
    let done: Bool
    let occurredOn: Int?
    let intent: Intent?

    var description: String {
        let intentText: String
        switch intent {
        case nil: intentText = "-"
        case .relativeOffset(let days): intentText = "r\(days)"
        case .pinned(let start, let end): intentText = "p\(start):\(end)"
        }
        return "[\(start),\(end)] \(done ? "done" : "pending") occ=\(occurredOn.map(String.init) ?? "-") \(intentText)"
    }
}

struct FormalGraphState: Hashable {
    let today: Int
    let serverToday: Int
    /// The Guide subscription of t1..t4; nil for the custom Todo.
    let subscriptions: [String?]
    let todos: [FormalGraphTodo]
}

struct FormalGraphStep: Hashable, CustomStringConvertible {
    let action: String
    /// Index into the graph's Todos (t1..t4).
    let target: Int
    let delta: Int?
    let mode: String?
    let occurredOn: Int?
    let description: String
    /// Distinct per step text, from 0.
    let ordinal: Int
}

struct FormalGraphEdge {
    let source: Int
    let step: FormalGraphStep
    /// "ok" or the model's refusal reason.
    let outcome: String
    /// The state after the step; a refused edge has destination == source.
    let destination: Int
}

struct FormalStateGraph {
    struct StaticTodo: Decodable {
        let id: String
        let kind: String
        let sortOrder: Int
    }

    struct Counts: Decodable {
        let states: Int
        let sources: Int
        let edges: Int
    }

    struct Header: Decodable {
        let version: Int
        let model: String
        let epoch: String
        let todos: [StaticTodo]
        let counts: Counts
        let sha256: [String: String]
    }

    let header: Header
    let states: [FormalGraphState]
    let edges: [FormalGraphEdge]
    /// The edges leaving each source state, as a range into edges (edges are sorted by source).
    let edgesBySource: [Int: Range<Int>]

    /// Loaded once per test process; every shard reads the same graph.
    @MainActor static let shared: Result<FormalStateGraph, Error> = Result { try FormalStateGraph.load() }

    static func load() throws -> FormalStateGraph {
        guard let folder = FormalGraphBundle.folder else { throw FormalGraphError.missingFixtures }
        let header = try JSONDecoder().decode(Header.self, from: Data(contentsOf: folder.appendingPathComponent("graph.json")))
        let states = try table("states", in: folder, header: header).map(parseState)
        var steps: [Substring: FormalGraphStep] = [:]
        let edges = try table("edges", in: folder, header: header).map { line in
            try parseEdge(line, steps: &steps, header: header)
        }
        var bySource: [Int: Range<Int>] = [:]
        var first = 0
        for index in edges.indices where index + 1 == edges.count || edges[index + 1].source != edges[index].source {
            bySource[edges[index].source] = first..<(index + 1)
            first = index + 1
        }
        return FormalStateGraph(header: header, states: states, edges: edges, edgesBySource: bySource)
    }

    private static func table(_ name: String, in folder: URL, header: Header) throws -> [Substring] {
        let packed = try Data(contentsOf: folder.appendingPathComponent("\(name).txt.deflate"))
        let data = try (packed as NSData).decompressed(using: .zlib) as Data
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == header.sha256[name] else { throw FormalGraphError.digest(name) }
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
    }

    private static func parseState(_ line: Substring) throws -> FormalGraphState {
        let halves = line.split(separator: "|")
        let context = halves[0].split(separator: " ")
        guard halves.count == 2, context.count == 6 else { throw FormalGraphError.line(String(line)) }
        return FormalGraphState(
            today: try int(context[0]),
            serverToday: try int(context[1]),
            subscriptions: context[2...].map { $0 == "-" ? nil : String($0) },
            todos: try halves[1].split(separator: " ").map(parseTodo)
        )
    }

    private static func parseTodo(_ text: Substring) throws -> FormalGraphTodo {
        let fields = text.split(separator: ",")
        guard fields.count == 5 else { throw FormalGraphError.line(String(text)) }
        let intent: FormalGraphTodo.Intent?
        if fields[4] == "-" {
            intent = nil
        } else if fields[4].first == "r" {
            intent = .relativeOffset(try int(fields[4].dropFirst()))
        } else {
            let bounds = fields[4].dropFirst().split(separator: ":")
            intent = .pinned(try int(bounds[0]), try int(bounds[1]))
        }
        return FormalGraphTodo(
            start: try int(fields[0]),
            end: try int(fields[1]),
            done: fields[2] == "d",
            occurredOn: fields[3] == "-" ? nil : try int(fields[3]),
            intent: intent
        )
    }

    private static func parseEdge(
        _ line: Substring, steps: inout [Substring: FormalGraphStep], header: Header
    ) throws -> FormalGraphEdge {
        let fields = line.split(separator: " ")
        guard fields.count == 8 else { throw FormalGraphError.line(String(line)) }
        let key = line[fields[1].startIndex..<fields[5].endIndex]
        if steps[key] == nil {
            guard let target = header.todos.firstIndex(where: { $0.id == fields[2] }) else {
                throw FormalGraphError.line(String(line))
            }
            steps[key] = FormalGraphStep(
                action: String(fields[1]),
                target: target,
                delta: fields[3] == "-" ? nil : try int(fields[3]),
                mode: fields[4] == "-" ? nil : String(fields[4]),
                occurredOn: fields[5] == "-" ? nil : try int(fields[5]),
                description: String(key),
                ordinal: steps.count
            )
        }
        guard let step = steps[key] else { throw FormalGraphError.line(String(line)) }
        return FormalGraphEdge(
            source: try int(fields[0]), step: step, outcome: String(fields[6]), destination: try int(fields[7])
        )
    }

    private static func int(_ text: Substring) throws -> Int {
        guard let value = Int(text) else { throw FormalGraphError.line(String(text)) }
        return value
    }
}

private final class FormalGraphBundleToken {}

enum FormalGraphBundle {
    static var folder: URL? {
        Bundle(for: FormalGraphBundleToken.self).url(forResource: "Fixtures", withExtension: nil)?
            .appendingPathComponent("FormalStateGraph", isDirectory: true)
    }
}

enum FormalGraphError: Error, CustomStringConvertible {
    case missingFixtures
    case digest(String)
    case line(String)

    var description: String {
        switch self {
        case .missingFixtures: return "Fixtures/FormalStateGraph is not in the ParentodoTests bundle; see project.yml"
        case .digest(let name): return "\(name).txt does not match the sha256 in graph.json"
        case .line(let text): return "graph line out of contract: \(text)"
        }
    }
}
