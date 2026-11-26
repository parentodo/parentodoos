import Foundation
import Testing
@testable import Parentodo

/// In the replay suite, not beside it, so it never loads graphs on the main actor while a replay waits for its holds.
/// To rewrite shift-requests.json after a re-export, run it with FORMAL_SYNC_RECORD_DIR (xcodebuild:
/// TEST_RUNNER_FORMAL_SYNC_RECORD_DIR) set to the Fixtures/FormalSyncGraph folder of the checkout.
extension FormalSyncGraphReplayTests {
    nonisolated static let recordDir = ProcessInfo.processInfo.environment["FORMAL_SYNC_RECORD_DIR"].flatMap { $0.isEmpty ? nil : $0 }

    @Test("each graph's shift ops send the requests shift-requests.json holds", arguments: FormalSyncGraph.scenarios)
    func requestsMatchFixture(_ scenario: String) async throws {
        let pinned = try FormalSyncShiftRequests.fixture()[scenario] ?? [:]
        guard !pinned.isEmpty || Self.recordDir != nil else { return }
        let graph = try FormalSyncGraph.shared(scenario)
        let plan = try FormalSyncGraphPlan.shared(graph)
        let sends = try Self.shallowestSends(graph, plan, covering: Set(pinned.keys), all: Self.recordDir != nil)
        var recorded: [String: [String: Any]] = [:]
        for (key, index) in sends.sorted(by: { $0.key < $1.key }) {
            let driver = FormalSyncGraphDriver(graph: graph)
            try await driver.setUp(try FormalSyncState(line: graph.states[graph.header.initialState]))
            var found: [String] = []
            for step in plan.path(to: graph.edges[index].source, in: graph) + [index] where found.isEmpty {
                let edge = graph.edges[step]
                let differences = try await driver.run(
                    edge, from: try FormalSyncState(line: graph.states[edge.source]),
                    to: try FormalSyncState(line: graph.states[edge.destination])
                )
                found = differences.filter { !$0.contains(FormalSyncShiftRequests.fileName) }
            }
            await driver.tearDown()
            #expect(found.isEmpty, "\(scenario) \(key) edge \(index): \(found)")
            recorded[key] = driver.recorded[key]
        }
        if let recordDir = Self.recordDir { try Self.record(recorded, scenario: scenario, in: recordDir) }
        #expect(Set(recorded.keys) == Set(pinned.keys), "\(scenario): the graph sends \(recorded.keys.sorted()), the file holds \(pinned.keys.sorted())")
        for (key, entry) in recorded.sorted(by: { $0.key < $1.key }) {
            let want = pinned[key].map(FormalSyncShiftRequests.text) ?? "nothing"
            #expect(FormalSyncShiftRequests.text(entry) == want, "\(scenario) \(key): the client sent \(FormalSyncShiftRequests.text(entry))")
        }
    }

    private static func shallowestSends(
        _ graph: FormalSyncGraph, _ plan: FormalSyncGraphPlan, covering: Set<String>, all: Bool
    ) throws -> [String: Int] {
        var sends: [String: Int] = [:]
        guard all || !covering.isEmpty else { return sends }
        let candidates = graph.edges.indices.filter {
            plan.dispositions[$0] == .drive && graph.edges[$0].action.hasPrefix("Send ")
                && !graph.edges[$0].outcome.hasPrefix("txn ")
        }.sorted { (plan.depth[graph.edges[$0].source], $0) < (plan.depth[graph.edges[$1].source], $1) }
        for index in candidates {
            let edge = graph.edges[index]
            let line = graph.states[edge.source]
            guard line.contains(#""kind":"chain""#) || line.contains(#""kind":"solo""#) else { continue }
            let words = edge.words.map(String.init)
            let source = try FormalSyncState(line: line)
            guard words.count > 2, let device = source.devices[words[1]] else { continue }
            let slot = words[2] == "direct" ? device.direct : device.drain.slot
            guard slot.op > 0, source.ops[slot.op - 1].isShift else { continue }
            let key = source.ops[slot.op - 1].requestKey
            if sends[key] == nil { sends[key] = index }
            if !all && covering.isSubset(of: sends.keys) { break }
        }
        return sends
    }

    private static func record(_ recorded: [String: [String: Any]], scenario: String, in folder: String) throws {
        let url = URL(fileURLWithPath: folder).appendingPathComponent(FormalSyncShiftRequests.fileName)
        var fixture = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] ?? [:]
        fixture[scenario] = recorded
        let data = try JSONSerialization.data(withJSONObject: fixture, options: [.prettyPrinted, .sortedKeys])
        try (data + Data("\n".utf8)).write(to: url)
    }
}
