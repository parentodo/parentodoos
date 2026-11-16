import Foundation
import Testing
@testable import Parentodo

// Every case swaps the process-wide FuzzyTodoCaptureRuntime.capture, so the cases run one at a time.
@Suite("Exact-day capture", .serialized) @MainActor
struct ExactDayTests {
#if compiler(>=6.4)
        @Test(
            "the exact-day tool preserves one civil day with one write",
            arguments: ["2026-12-25", "2026-12-31", "2027-01-01", "2028-02-29"]
        )
        @available(iOS 27.3, *)
        func preservesExactDay(_ expected: String) async throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let date = try #require(Date.fromISODateString(expected))
            let lateEvening = try #require(calendar.date(bySettingHour: 23, minute: 0, second: 0, of: date))
            let recorder = ExactDayRecordingCapture()
            let previous = FuzzyTodoCaptureRuntime.capture
            FuzzyTodoCaptureRuntime.capture = recorder
            defer { FuzzyTodoCaptureRuntime.capture = previous }

            let intent = CaptureExactTodoToolIntent()
            intent.taskTitle = "Dentist appointment"
            intent.day = lateEvening
            _ = try await intent.perform()

            #expect(recorder.requests.count == 1)
            let request = try #require(recorder.requests.first)
            #expect(request.title == "Dentist appointment")
            #expect(request.windowStart == expected)
            #expect(request.windowEnd == expected)
            #expect(request.precision == .day)
            #expect(request.selection?.kind == .month)
            #expect(request.selection?.year == calendar.component(.year, from: lateEvening))
            #expect(request.selection?.month == calendar.component(.month, from: lateEvening))
            #expect(request.selection?.portion == .date)
            #expect(request.selection?.day == calendar.component(.day, from: lateEvening))
            #expect(request.dueAt == nil)
            #expect(request.subjectKind == .family)
            #expect(request.guideId == nil)
            #expect(request.memberIds.isEmpty)
        }
#endif
}

@MainActor
private final class ExactDayRecordingCapture: FuzzyTodoCapturing {
    var requests: [CustomTodoCreationRequest] = []

    func prepareForSiriCapture() async {}

    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {
        requests.append(request)
    }
}
