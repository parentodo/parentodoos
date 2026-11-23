import Foundation
import Testing
@testable import Parentodo

/// Replays the F1, H1 and F2 seed traces through the real coordinator and requires the model state after
/// every step. Each seed ends in the defect TLC found, so it goes red when the defect's fix lands (S6 for F1
/// and H1, S7 for F2) and is flipped in that commit.
@Suite("Formal reconciler seed replay", .serialized)
@MainActor
struct FormalReconcilerSeedReplayTests {

    /// Replays branches that share their actions up to a point. After each step the branches whose
    /// expectation Swift did not reach are dropped. Returns the branch that Swift followed to its end.
    private func replay(_ branches: [SeedTrace]) async throws -> SeedTrace {
        let driver = FormalReconcilerDriver()
        var alive = branches
        var index = 0
        do {
            while let first = alive.first, index < first.steps.count {
                let action = first.steps[index].action
                guard alive.allSatisfy({ index < $0.steps.count && $0.steps[index].action == action }) else {
                    throw ReplayFailure(description: "branches disagree on step \(index + 1)")
                }
                let step = "\(first.name) step \(index + 1) \(action)"
                try await driver.perform(action)
                let candidates = alive.map { $0.steps[index].expected }
                let reached = try await driver.settle(to: candidates, step: step)
                alive = alive.filter { $0.steps[index].expected == candidates[reached] }
                try driver.label(alive[0].steps[index].passGates, step: step)
                index += 1
            }
        } catch {
            await driver.tearDown()
            throw error
        }
        await driver.tearDown()
        guard let reached = alive.first, index == reached.steps.count else {
            throw ReplayFailure(description: "no branch reached its last step")
        }
        return reached
    }

    private func assertDefect(_ trace: SeedTrace) {
        let last = trace.steps[trace.steps.count - 1].expected
        let desired = ReconcilerConcretizer.desired(finalWorld(trace), day: 0, session: 2)
        #expect(last.live != desired, "\(trace.name) ends in OS = Desired, so it does not pin the defect")
    }

    private func finalWorld(_ trace: SeedTrace) -> [AbstractValue] {
        trace.steps.reduce(trace.world) { world, step in
            switch step.action {
            case .ready(let next), .change(let next): next
            default: world
            }
        }
    }

    @Test("F1: the pass that captured its Todos first re-adds a closed Todo's briefing",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func staleSnapshotSeed() async throws {
        let reached = try await replay([ReconcilerSeedTraces.f1])
        assertDefect(reached)
    }

    @Test("H1: a pass started while the session loads empties the queue last",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func loadingPassSeed() async throws {
        let reached = try await replay([ReconcilerSeedTraces.h1])
        assertDefect(reached)
    }

    @Test("F2: the unchained denied drop races the reconcile queued behind the same pass",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func deniedDropSeed() async throws {
        let reached = try await replay([ReconcilerSeedTraces.f2DropLast, ReconcilerSeedTraces.f2DropFirst])
        print("RECONCILER-SEED F2 branch=\(reached.name)")
        if reached.name == ReconcilerSeedTraces.f2DropLast.name {
            assertDefect(reached)
        }
    }
}
