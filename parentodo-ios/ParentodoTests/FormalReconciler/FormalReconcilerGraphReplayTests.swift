import Foundation
import Testing
@testable import Parentodo

/// Replays the walk cover of today's state graphs (GraphRace, GraphSession, GraphPermission, GraphRefreshLanded)
/// through the real coordinator: every driver edge an initial state reaches through single-result edges is driven
/// at least once, and Swift must reach the model state after every step (one of the results at a walk's last step).
/// 256 shards; FormalReconcilerGraphCatalog.selectedShards says which run in this process.
@Suite("Formal reconciler graph replay", .serialized)
@MainActor
struct FormalReconcilerGraphReplayTests {

    @Test("the graph fixtures load and every shard holds walks")
    func fixturesLoad() throws {
        let walks = try FormalReconcilerGraphCatalog.loaded.get().walks
        #expect(walks.count >= FormalReconcilerGraphCatalog.shardCount)
        for shard in 0..<FormalReconcilerGraphCatalog.shardCount {
            #expect(try !FormalReconcilerGraphCatalog.walks(inShard: shard).isEmpty, "shard \(shard) is empty")
        }
    }

    @Test("each shard of the reconciler graphs replays walk by walk", ProcessWideStateSerialized(),
          .timeLimit(.minutes(10)), arguments: FormalReconcilerGraphCatalog.selectedShards)
    func replayShard(_ shard: Int) async throws {
        let clock = ContinuousClock()
        let started = clock.now
        var problems: [String] = []
        var steps = 0
        let walks = try FormalReconcilerGraphCatalog.walks(inShard: shard)
        for walk in walks {
            let branches = try FormalReconcilerGraphCatalog.branches(of: walk)
            steps += branches.first?.steps.count ?? 0
            do {
                _ = try await FormalReconcilerDriver.replay(branches)
            } catch {
                problems.append(String(describing: error))
                // A failing walk waits out the settle deadline; five name the defect without a timeout.
                if problems.count == 5 { break }
            }
        }
        print("RECONCILER-GRAPH shard=\(shard) walks=\(walks.count) steps=\(steps) problems=\(problems.count) "
            + "elapsed=\(clock.now - started)")
        #expect(problems.isEmpty, "shard \(shard): \(problems.count) walks fail; first: \(problems.prefix(3).joined(separator: "\n"))")
    }
}
