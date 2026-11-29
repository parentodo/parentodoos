// replay-pin: cd86c308cdd9
import CryptoKit
import Foundation
@testable import Parentodo

/// One M-ANCHOR state graph (Fixtures/FormalAnchorGraph/<cfg>): every state AnchorReplay reaches within the cfg's
/// bounds and every action it enables there, with the model's successor or refusal. Exported by
/// .agents/skills/formal-anchor-replay/export-anchor-graph.sh; export-anchor-graph.js documents the text format.
/// States stay text until an edge needs one, so the 3.5M-edge recalc graph fits in one test process.
struct FormalAnchorGraph {
    struct StaticTodo: Decodable {
        let id: String
        let subscription: String
        let rule: String
        let anchorKind: String
        let sortOrder: Int
    }

    struct Rule: Decodable {
        let name: String
        let distanceMonths: Int
        let distanceDays: Int
        let targetDay: Int
        let durationMonths: Int
        let durationDays: Int
    }

    struct Birth: Decodable {
        let day: Int
        let timestamp: String
    }

    struct Counts: Decodable {
        let states: Int
        let sources: Int
        let edges: Int
    }

    struct Header: Decodable {
        let model: String
        let epoch: String
        let todos: [StaticTodo]
        let rules: [Rule]
        let births: [String: Birth]
        let counts: Counts
        let sha256: [String: String]
    }

    struct Edge {
        let source: Int32
        let step: Int32
        let outcome: UInt8
        let destination: Int32
    }

    let cfg: String
    let header: Header
    let states: [Substring]
    let steps: [AnchorStep]
    let outcomes: [String]
    let edges: [Edge]

    static func load(_ cfg: String) throws -> FormalAnchorGraph {
        guard let root = FormalGraphBundle.fixtures else { throw FormalGraphError.missingFixtures }
        let folder = root.appendingPathComponent("FormalAnchorGraph/\(cfg)", isDirectory: true)
        let header = try JSONDecoder().decode(Header.self, from: Data(contentsOf: folder.appendingPathComponent("graph.json")))
        let states = try table("states", in: folder, header: header)
        var stepIds: [Substring: Int32] = [:]
        var steps: [AnchorStep] = []
        var outcomeIds: [Substring: UInt8] = [:]
        var outcomes: [String] = []
        var edges: [Edge] = []
        edges.reserveCapacity(header.counts.edges)
        for line in try table("edges", in: folder, header: header) {
            let fields = line.split(separator: " ")
            guard fields.count == 8, let source = Int32(fields[0]), let destination = Int32(fields[7]) else {
                throw FormalGraphError.line(String(line))
            }
            let key = line[fields[1].startIndex..<fields[5].endIndex]
            let step: Int32
            if let known = stepIds[key] {
                step = known
            } else {
                step = Int32(steps.count)
                steps.append(try AnchorStep(fields[1...5], header: header))
                stepIds[key] = step
            }
            let outcome: UInt8
            if let known = outcomeIds[fields[6]] {
                outcome = known
            } else {
                outcome = UInt8(outcomes.count)
                outcomes.append(String(fields[6]))
                outcomeIds[fields[6]] = outcome
            }
            edges.append(Edge(source: source, step: step, outcome: outcome, destination: destination))
        }
        return FormalAnchorGraph(cfg: cfg, header: header, states: states, steps: steps, outcomes: outcomes, edges: edges)
    }

    private static func table(_ name: String, in folder: URL, header: Header) throws -> [Substring] {
        let packed = try Data(contentsOf: folder.appendingPathComponent("\(name).txt.deflate"))
        let data = try (packed as NSData).decompressed(using: .zlib) as Data
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == header.sha256[name] else { throw FormalGraphError.digest(name) }
        return String(decoding: data, as: UTF8.self).split(separator: "\n")
    }
}

/// "<action> <target> <months>:<days> <mode> <op>"
struct AnchorStep: Hashable, CustomStringConvertible {
    let action: String
    let target: Int
    let months: Int
    let days: Int
    let mode: String
    let description: String

    init(_ fields: ArraySlice<Substring>, header: FormalAnchorGraph.Header) throws {
        let parts = Array(fields)
        let offset = parts[2].split(separator: ":")
        guard parts.count == 5, offset.count == 2, let months = Int(offset[0]), let days = Int(offset[1]),
              let target = header.todos.firstIndex(where: { $0.id == parts[1] }) else {
            throw FormalGraphError.line(parts.joined(separator: " "))
        }
        action = String(parts[0])
        self.target = target
        self.months = months
        self.days = days
        mode = String(parts[3])
        description = parts.joined(separator: " ")
    }
}

/// A Todo of a state: "status,start,end,prev,byCascade,intent,due" (status p|d|a, prev -|p|d, intent - | r<m>:<d> |
/// p<start>:<end>, due -|r|c). An absent Todo ("x") is nil.
struct AnchorTodo: Hashable, CustomStringConvertible {
    enum Intent: Hashable {
        case none
        case relative(months: Int, days: Int)
        case pinned(start: Int, end: Int)
    }

    var status: Character
    var start: Int
    var end: Int
    var prev: Character
    var byCascade: Bool
    var intent: Intent
    var due: Character

    var description: String {
        let intentText: String
        switch intent {
        case .none: intentText = "-"
        case let .relative(months, days): intentText = "r\(months):\(days)"
        case let .pinned(start, end): intentText = "p\(start):\(end)"
        }
        return "\(status),\(start),\(end),\(prev),\(byCascade ? 1 : 0),\(intentText),\(due)"
    }

    static func parse(_ text: Substring) throws -> AnchorTodo? {
        if text == "x" { return nil }
        let fields = text.split(separator: ",")
        guard fields.count == 7, let start = Int(fields[1]), let end = Int(fields[2]),
              let status = fields[0].first, let prev = fields[3].first, let due = fields[6].first else {
            throw FormalGraphError.line(String(text))
        }
        let intent: Intent
        if fields[5] == "-" {
            intent = .none
        } else {
            let bounds = fields[5].dropFirst().split(separator: ":").compactMap { Int($0) }
            guard bounds.count == 2 else { throw FormalGraphError.line(String(text)) }
            intent = fields[5].first == "r" ? .relative(months: bounds[0], days: bounds[1]) : .pinned(start: bounds[0], end: bounds[1])
        }
        return AnchorTodo(status: status, start: start, end: end, prev: prev, byCascade: fields[4] == "1", intent: intent, due: due)
    }
}

/// "<today> <backfill s1> <backfill s2> <hasRule t1t2t3>|<t1> <t2> <t3> <civil,ts,row,archived> <s1,s2> <ops>"
struct AnchorState {
    let today: Int
    let conflict: [Bool]
    let hasRule: [Bool]
    let todos: [AnchorTodo?]
    let civil: String?
    let ts: String
    let row: String
    let archived: Bool
    let anchors: [Int?]

    init(_ line: Substring) throws {
        let halves = line.split(separator: "|")
        guard halves.count == 2 else { throw FormalGraphError.line(String(line)) }
        let context = halves[0].split(separator: " ")
        let parts = halves[1].split(separator: " ")
        guard context.count == 4, parts.count == 6, let today = Int(context[0]) else { throw FormalGraphError.line(String(line)) }
        let member = parts[3].split(separator: ",")
        let anchors = parts[4].split(separator: ",")
        guard member.count == 4, anchors.count == 2 else { throw FormalGraphError.line(String(line)) }
        self.today = today
        conflict = [context[1] == "c", context[2] == "c"]
        hasRule = context[3].map { $0 == "1" }
        todos = try parts[0..<3].map(AnchorTodo.parse)
        civil = member[0] == "-" ? nil : String(member[0])
        ts = String(member[1])
        row = String(member[2])
        archived = member[3] == "1"
        self.anchors = anchors.map { Int($0) }
    }
}

extension FormalGraphBundle {
    // replay-path: none (the Fixtures folder of the test bundle, a copy of parentodo-ios/ParentodoTests/Fixtures)
    static var fixtures: URL? {
        folder?.deletingLastPathComponent()
    }
}
