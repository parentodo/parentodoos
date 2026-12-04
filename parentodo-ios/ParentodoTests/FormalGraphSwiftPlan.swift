import Foundation
@testable import Parentodo

/// Which state-graph edges the Swift replay drives. Swift has no server date, so its input is the edge's client
/// today, subscriptions, Todos and step. Edges with the same Swift input are driven once: the first one whose server
/// date is within a day of the client today (the model then checks the floor with the client today, as Swift does)
/// stands for the rest. An edge in range must expect what that edge expects. An edge out of range (the model refuses
/// a shift there with today_out_of_range, a server check, SR-006) is not driven. A pinned chain request (SR-065)
/// has no iOS form, so it is not driven either.
struct FormalGraphSwiftPlan {
    enum Disposition: Equatable {
        case drive
        /// The same Swift input as edge `as`, which expects the same.
        case sameInput(as: Int)
        /// The same Swift input as edge `as`; the model refuses this one on the server date (SR-006).
        case serverOnly(as: Int)
        /// A pinned chain request: iOS has no way to send one (SR-065).
        case pinnedChain
    }

    let dispositions: [Disposition]
    /// The edges to drive, in edge order.
    let driven: [Int]
    /// Edges whose Swift input has an in-range twin with another expectation, or none at all.
    let problems: [String]

    /// What Swift reads of a state: everything but the server date.
    private struct ClientState: Hashable {
        let today: Int
        let subscriptions: [String?]
        let todos: [FormalGraphTodo]
    }

    static func isInRange(_ state: FormalGraphState) -> Bool {
        abs(state.today - state.serverToday) <= 1
    }

    init(graph: FormalStateGraph) {
        var clientId: [ClientState: Int] = [:]
        let clientIds = graph.states.map { state in
            let key = ClientState(today: state.today, subscriptions: state.subscriptions, todos: state.todos)
            if let id = clientId[key] { return id }
            clientId[key] = clientId.count
            return clientId.count - 1
        }
        let steps = (graph.edges.map(\.step.ordinal).max() ?? 0) + 1
        func input(_ edge: FormalGraphEdge) -> Int { clientIds[edge.source] * steps + edge.step.ordinal }
        func sameExpectation(_ first: FormalGraphEdge, _ other: FormalGraphEdge) -> Bool {
            first.outcome == other.outcome
                && graph.states[first.destination].todos == graph.states[other.destination].todos
        }

        var dispositions = [Disposition](repeating: .drive, count: graph.edges.count)
        var problems: [String] = []
        var canonical: [Int: Int] = [:]
        for pass in [true, false] {
            for (index, edge) in graph.edges.enumerated() where Self.isInRange(graph.states[edge.source]) == pass {
                if edge.step.action == "ShiftChain", edge.step.mode == "pinned" {
                    dispositions[index] = .pinnedChain
                    continue
                }
                let key = input(edge)
                guard let first = canonical[key] else {
                    canonical[key] = index
                    if !pass { problems.append("edge \(index): out of range with no in-range twin") }
                    continue
                }
                if sameExpectation(graph.edges[first], edge) {
                    dispositions[index] = .sameInput(as: first)
                } else if !pass, edge.outcome == "today_out_of_range" {
                    dispositions[index] = .serverOnly(as: first)
                } else {
                    problems.append("edge \(index) expects \(edge.outcome), its twin edge \(first) \(graph.edges[first].outcome)")
                }
            }
        }
        self.dispositions = dispositions
        driven = dispositions.indices.filter { dispositions[$0] == .drive }
        self.problems = problems
    }
}
