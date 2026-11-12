import Foundation
import Testing
@testable import Parentodo

@Suite("Fuzzy capture dialog honesty", .serialized)
@MainActor
struct FuzzyCaptureDialogTests {
    private let plan = FuzzyTodoCapturePlan(
        title: "Dentist appointment",
        scope: .month(year: 2027, month: 5, portion: .mid)
    )

    private func run(_ capture: any FuzzyTodoCapturing) async -> FuzzyTodoCaptureOutcome {
        let previous = FuzzyTodoCaptureRuntime.capture
        FuzzyTodoCaptureRuntime.capture = capture
        defer { FuzzyTodoCaptureRuntime.capture = previous }
        let plan = self.plan
        return await FuzzyTodoCaptureFlow.run(
            "next month mid-month dentist appointment",
            year: nil,
            isSupported: true,
            resolve: { _, _ in .success(plan) }
        )
    }

    @Test("a local enqueue is queued, not saved")
    func localEnqueueIsQueued() async {
        let outcome = await run(LegacyFuzzyCapture())

        guard case let .queued(queuedPlan) = outcome else {
            Issue.record("expected .queued for a local enqueue, got \(outcome)")
            return
        }
        #expect(queuedPlan == plan)
    }

    @Test("the queued dialog differs from the server-confirmed dialog")
    func queuedDialogDiffersFromSaved() {
        let queued = FuzzyTodoCaptureFlow.queuedText(for: plan, spoken: "dentist")
        let saved = FuzzyTodoCaptureFlow.savedText(for: plan, spoken: "dentist")

        #expect(queued != saved)
        #expect(queued.contains(plan.title))
        #expect(saved.contains(plan.title))
        #expect(!queued.hasPrefix("Saved"))
    }

    @Test("a server confirmation is saved")
    func serverConfirmationIsSaved() async {
        let outcome = await run(ReportingFuzzyCapture(.confirmed))

        guard case let .saved(savedPlan) = outcome else {
            Issue.record("expected .saved after server confirmation, got \(outcome)")
            return
        }
        #expect(savedPlan == plan)
    }

    @Test("a server rejection is surfaced as a failure")
    func serverRejectionIsSurfaced() async {
        let outcome = await run(ReportingFuzzyCapture(.rejected))

        guard case .failed = outcome else {
            Issue.record("expected .failed for a server rejection, got \(outcome)")
            return
        }
    }

    @Test("a thrown capture error is surfaced as a failure")
    func thrownCaptureErrorIsSurfaced() async {
        let outcome = await run(ThrowingFuzzyCapture())

        guard case .failed = outcome else {
            Issue.record("expected .failed for a thrown capture error, got \(outcome)")
            return
        }
    }
}

@MainActor
private final class LegacyFuzzyCapture: FuzzyTodoCapturing {
    func prepareForSiriCapture() async {}
    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {}
}

@MainActor
private final class ReportingFuzzyCapture: FuzzyTodoCapturing {
    private let report: CustomTodoCaptureReport

    init(_ report: CustomTodoCaptureReport) {
        self.report = report
    }

    func prepareForSiriCapture() async {}
    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {}

    func captureCustomTodoReport(
        _ request: CustomTodoCreationRequest
    ) async throws -> CustomTodoCaptureReport {
        report
    }
}

@MainActor
private final class ThrowingFuzzyCapture: FuzzyTodoCapturing {
    struct Rejected: Error {}

    func prepareForSiriCapture() async {}
    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {
        throw Rejected()
    }
}
