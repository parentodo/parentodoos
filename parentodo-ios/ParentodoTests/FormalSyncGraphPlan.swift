import Foundation

/// Which edges the Swift replay drives, from the fixtures alone. The model abstracts two things the code does
/// differently, so an edge that one of `rules` matches lands the code in another state than the model's successor;
/// it is driven and must differ in one of the rule's signatures. Each edge is reached by a code witness: the
/// shortest path from the initial state that uses no rule edge (ties by edge order). A state no such path reaches
/// exists only in the model, and its edges are counted, not driven.
struct FormalSyncGraphPlan: Sendable {
    enum Disposition: Hashable, Sendable {
        case drive
        case rule(String)
        case modelOnly
    }

    struct Rule: Sendable {
        let id: String
        let why: String
        let signatures: [String]
    }

    static let rules = [
        Rule(
            id: "DRAIN-END",
            why: "the model ends a drain pass in its own DrainPick step; the code ends it when the last listed op "
                + "returns, so a DrainStart, RetryFires or deferred direct ack in between finds no running pass (a new "
                + "drain with an empty confirmed set) or a pending key the pass has already taken",
            signatures: ["drain ", "holds", "retry", "sched"]
        ),
        Rule(
            id: "SCHED-MERGE",
            why: "the model's sched is one flag; the code's drainLauncher starts one drain per call, so a second "
                + "launch before DrainStart is a second drain the model does not have",
            signatures: ["sched"]
        )
    ]

    let dispositions: [Disposition]
    let witnessEdge: [Int?]
    let depth: [Int]

    func path(to state: Int, in graph: FormalSyncGraph) -> [Int] {
        var path: [Int] = []
        var current = state
        while let edge = witnessEdge[current] {
            path.append(edge)
            current = graph.edges[edge].source
        }
        return path.reversed()
    }

    func cost(of edge: Int, in graph: FormalSyncGraph) -> Int {
        dispositions[edge] == .modelOnly ? 0 : depth[graph.edges[edge].source] + 1
    }

    @MainActor private static var plans: [String: FormalSyncGraphPlan] = [:]

    @MainActor
    static func shared(_ graph: FormalSyncGraph) throws -> FormalSyncGraphPlan {
        if let plan = plans[graph.header.scenario] { return plan }
        let plan = try FormalSyncGraphPlan(graph: graph)
        plans[graph.header.scenario] = plan
        return plan
    }

    init(graph: FormalSyncGraph) throws {
        // Only the states a rule reads are decoded: this runs once per process, inside one test's 60 s.
        var states = [FormalSyncPlanState?](repeating: nil, count: graph.states.count)
        func state(_ index: Int) throws -> FormalSyncPlanState {
            if let state = states[index] { return state }
            let state = try FormalSyncPlanState(line: graph.states[index])
            states[index] = state
            return state
        }
        var dispositions = [Disposition](repeating: .drive, count: graph.edges.count)
        for (index, edge) in graph.edges.enumerated() {
            if let rule = try Self.rule(for: edge, source: { try state(edge.source) }, target: { try state(edge.destination) }) {
                dispositions[index] = .rule(rule)
            }
        }
        var witnessEdge = [Int?](repeating: nil, count: graph.states.count)
        var depth = [Int](repeating: -1, count: graph.states.count)
        var queue = [graph.header.initialState]
        depth[graph.header.initialState] = 0
        var head = 0
        while head < queue.count {
            let state = queue[head]
            head += 1
            for index in graph.edgesBySource[state] ?? 0..<0 where dispositions[index] == .drive {
                let next = graph.edges[index].destination
                guard depth[next] < 0 else { continue }
                depth[next] = depth[state] + 1
                witnessEdge[next] = index
                queue.append(next)
            }
        }
        for (index, edge) in graph.edges.enumerated() where depth[edge.source] < 0 {
            dispositions[index] = .modelOnly
        }
        self.dispositions = dispositions
        self.witnessEdge = witnessEdge
        self.depth = depth.map { max($0, 0) }
    }

    private static func rule(
        for edge: FormalSyncGraph.Edge, source: () throws -> FormalSyncPlanState, target: () throws -> FormalSyncPlanState
    ) throws -> String? {
        let words = edge.words
        guard words.count > 1, ["DrainStart", "RetryFires", "Ack", "UserToggle", "GoOnline"].contains(words[0]) else {
            return nil
        }
        let device = String(words[1])
        guard let before = try source().devices[device] else { return nil }
        switch words[0] {
        case "DrainStart", "RetryFires":
            return before.endOfPass && (before.again || before.confirmed) ? "DRAIN-END" : nil
        case "Ack":
            guard words.count > 2, words[2] == "direct", before.endOfPass else { return nil }
            return try target().devices[device]?.directAck == "deferred" ? "DRAIN-END" : nil
        case "UserToggle":
            return try before.scheduled && target().nextOp > source().nextOp ? "SCHED-MERGE" : nil
        default:
            return before.scheduled ? "SCHED-MERGE" : nil
        }
    }
}

private struct FormalSyncPlanState {
    struct Device {
        let endOfPass: Bool
        let again: Bool
        let confirmed: Bool
        let scheduled: Bool
        let directAck: String
    }

    let nextOp: Int
    let devices: [String: Device]

    init(line: Substring) throws {
        guard let json = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let nextOp = json["nextOp"] as? Int, let drains = json["drain"] as? [String: [String: Any]],
              let scheduled = json["sched"] as? [String: Bool], let direct = json["direct"] as? [String: [String: Any]]
        else { throw FormalSyncGraphError.line(String(line.prefix(80))) }
        self.nextOp = nextOp
        var devices: [String: Device] = [:]
        for (name, drain) in drains {
            let confirmed = Set(drain["conf"] as? [Int] ?? [])
            let list = Set(drain["list"] as? [Int] ?? [])
            let slot = drain["slot"] as? [String: Any]
            devices[name] = Device(
                endOfPass: drain["run"] as? Bool == true && slot?["ph"] as? String == "none"
                    && drain["loaded"] as? Bool == true && list.isSubset(of: confirmed),
                again: drain["again"] as? Bool == true, confirmed: !confirmed.isEmpty,
                scheduled: scheduled[name] == true, directAck: direct[name]?["ack"] as? String ?? ""
            )
        }
        self.devices = devices
    }
}
