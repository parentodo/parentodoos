import Foundation
import Testing
@testable import Parentodo

/// Replays the F1, H1 and F2 seed traces through the real coordinator and requires the model state after
/// every step. The seeds come from the model with the fixes (S6 for F1 and H1, S6 and S7 for F2) and end
/// in OS = Desired.
@Suite("Formal reconciler seed replay", .serialized)
@MainActor
struct FormalReconcilerSeedReplayTests {

    private func replay(_ branches: [SeedTrace]) async throws -> SeedTrace {
        try await FormalReconcilerDriver.replay(branches)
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
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func staleSnapshotSeed() async throws {
        let reached = try await replay([ReconcilerSeedTraces.f1])
        assertFixed(reached)
    }

    @Test("H1: a pass started while the session loads keeps the ready pass's queue",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func loadingPassSeed() async throws {
        let reached = try await replay([ReconcilerSeedTraces.h1])
        assertFixed(reached)
    }

    @Test("F2: the denied drop runs in the chain, and the pass linked after it adds the briefing again",
          ProcessWideStateSerialized(), .timeLimit(.minutes(10)))
    func deniedDropSeed() async throws {
        let reached = try await replay([ReconcilerSeedTraces.f2])
        assertFixed(reached)
    }
}
