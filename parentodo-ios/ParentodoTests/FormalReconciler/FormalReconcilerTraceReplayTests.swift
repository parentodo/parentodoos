import Foundation
import Testing
@testable import Parentodo

/// Replays every TLC-exported behaviour of RescheduleCoordinator.tla (today's code: FIX = {}, REFRESH = "none",
/// Decided bounds, PRIO = TRUE) through the real coordinator. Swift must reach the model state after every step.
@Suite("Formal reconciler trace replay", .serialized)
@MainActor
struct FormalReconcilerTraceReplayTests {

    @Test("the export holds at least 200 traces and every one decodes")
    func fixturesDecode() throws {
        let names = FormalReconcilerTraceCatalog.names()
        #expect(names.count >= 200, "Fixtures/FormalReconcilerTraces holds \(names.count) traces")
        for name in names {
            _ = try FormalReconcilerTraceCatalog.load(name)
        }
    }

    @Test("Swift reaches the model state after every step of the trace", ProcessWideStateSerialized(),
          .timeLimit(.minutes(10)), arguments: FormalReconcilerTraceCatalog.names())
    func traceReplays(name: String) async throws {
        let trace = try FormalReconcilerTraceCatalog.load(name)
        _ = try await FormalReconcilerDriver.replay([trace])
    }
}
