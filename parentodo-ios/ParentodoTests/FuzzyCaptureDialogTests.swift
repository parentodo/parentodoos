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

    private enum Observed {
        case queued(FuzzyTodoCapturePlan)
        case saved(FuzzyTodoCapturePlan)
        case failed
        case other
    }

    private func run(_ capture: any FuzzyTodoCapturing) async -> Observed {
        let strong = capture
        let previous = FuzzyTodoCaptureRuntime.capture
        FuzzyTodoCaptureRuntime.capture = strong
        defer { FuzzyTodoCaptureRuntime.capture = previous }
        let plan = self.plan
        let outcome = await FuzzyTodoCaptureFlow.run(
            "next month mid-month dentist appointment",
            year: nil,
            isSupported: true,
            resolve: { _, _ in .success(plan) }
        )
        switch outcome {
        case let .queued(queuedPlan): return .queued(queuedPlan)
        case let .saved(savedPlan): return .saved(savedPlan)
        case .failed: return .failed
        default: return .other
        }
    }

    @Test("a local enqueue is queued, not saved")
    func localEnqueueIsQueued() async {
        let observed = await run(LegacyFuzzyCapture())

        guard case let .queued(queuedPlan) = observed else {
            Issue.record("expected .queued for a local enqueue, got \(observed)")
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
        let observed = await run(ReportingFuzzyCapture(.acknowledged))

        guard case let .saved(savedPlan) = observed else {
            Issue.record("expected .saved after server confirmation, got \(observed)")
            return
        }
        #expect(savedPlan == plan)
    }

    @Test("a server rejection is surfaced as a failure")
    func serverRejectionIsSurfaced() async {
        let observed = await run(ReportingFuzzyCapture(.rejected))

        guard case .failed = observed else {
            Issue.record("expected .failed for a server rejection, got \(observed)")
            return
        }
    }

    @Test("a thrown capture error is surfaced as a failure")
    func thrownCaptureErrorIsSurfaced() async {
        let observed = await run(ThrowingFuzzyCapture())

        guard case .failed = observed else {
            Issue.record("expected .failed for a thrown capture error, got \(observed)")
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
    private let state: TodoMutationState

    init(_ state: TodoMutationState) {
        self.state = state
    }

    func prepareForSiriCapture() async {}
    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {}

    func captureCustomTodoReport(
        _ request: CustomTodoCreationRequest
    ) async throws -> TodoMutationState {
        state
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
