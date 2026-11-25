import Foundation

/// Which edges the Swift replay drives, from the fixtures alone. A rule names a model abstraction the code does
/// differently: an edge it matches would land the code in another state than the model's successor, so it is driven
/// and must differ only in the rule's signatures. No rule is left: S2b (2026-11-25) made the model end a drain pass
/// when its last op returns (was DRAIN-END) and count drain launches (was SCHED-MERGE), so every edge is compared in
/// full. Each edge is reached by a code witness: the shortest path from the initial state that uses no rule edge
/// (ties by edge order). A state no such path reaches exists only in the model, and its edges are counted, not driven.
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

    static let rules: [Rule] = []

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
        var dispositions = [Disposition](repeating: .drive, count: graph.edges.count)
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
}
