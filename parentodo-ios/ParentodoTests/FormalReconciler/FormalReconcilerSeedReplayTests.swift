import Foundation
import Testing
@testable import Parentodo

/// Replays the F1, H1 and F2 seed traces through the real coordinator and requires the model state after
/// every step. F1 and H1 come from the model with S6 and end in OS = Desired. F2 ends in the defect TLC
/// found, so it goes red when S7 lands and is flipped then.
@Suite("Formal reconciler seed replay", .serialized)
@MainActor
struct FormalReconcilerSeedReplayTests {

    private func replay(_ branches: [SeedTrace]) async throws -> SeedTrace {
        try await FormalReconcilerDriver.replay(branches)
    }

    private func assertDefect(_ trace: SeedTrace) {
        let last = trace.steps[trace.steps.count - 1].expected
        let desired = ReconcilerConcretizer.desired(finalWorld(trace), day: 0, session: 2)
        #expect(last.live != desired, "\(trace.name) ends in OS = Desired, so it does not pin the defect")
    }

    private func assertFixed(_ trace: SeedTrace) {
        let last = trace.steps[trace.steps.count - 1].expected
        let desired = ReconcilerConcretizer.desired(finalWorld(trace), day: 0, session: 2)
        #expect(last.live == desired, "\(trace.name) does not end in OS = Desired")
        #expect(last.claims == Set(desired.map(\.id)), "\(trace.name) does not claim exactly OS")
    }

    private func finalWorld(_ trace: SeedTrace) -> [AbstractValue] {
        trace.steps.reduce(trace.world) { world, step in
            switch step.action {
            case .ready(let next), .change(let next): next
            default: world
            }
        }
    }

    @Test("F1: the pass that started first plans after the Todo closed and adds no briefing",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func staleSnapshotSeed() async throws {
        let reached = try await replay([ReconcilerSeedTraces.f1])
        assertFixed(reached)
    }

    @Test("H1: a pass started while the session loads keeps the ready pass's queue",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func loadingPassSeed() async throws {
        let reached = try await replay([ReconcilerSeedTraces.h1])
        assertFixed(reached)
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
