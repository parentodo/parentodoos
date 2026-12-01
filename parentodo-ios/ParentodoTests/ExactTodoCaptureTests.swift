import Foundation
import Testing
@testable import Parentodo

// Cases that swap the process-wide FuzzyTodoCaptureRuntime.capture force one case at a time.
@Suite("Exact-day capture", .serialized) @MainActor
struct ExactDayTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func civilDay(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
    }

    @Test(
        "the exact-day tool preserves one civil day with one write",
        arguments: ["2026-12-25", "2026-12-31", "2027-01-01", "2028-02-29"]
    )
    func preservesExactDay(_ expected: String) async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = try #require(Date.fromISODateString(expected))
        let lateEvening = try #require(calendar.date(bySettingHour: 23, minute: 0, second: 0, of: date))
        // Pin today to the same civil day so the refusal never depends on the run date.
        guard case let .ready(request) = ExactTodoCaptureDecision.request(
            title: "Dentist appointment", day: lateEvening, calendar: calendar, today: lateEvening
        ) else {
            Issue.record("a pinned today must build the create")
            return
        }
        let recorder = ExactDayRecordingCapture()
        let previous = FuzzyTodoCaptureRuntime.capture
        FuzzyTodoCaptureRuntime.capture = recorder
        defer { FuzzyTodoCaptureRuntime.capture = previous }
        _ = try await FuzzyTodoCaptureRuntime.submitReportingServer(request)

        #expect(recorder.requests.count == 1)
        let sent = try #require(recorder.requests.first)
        #expect(sent.title == "Dentist appointment")
        #expect(sent.windowStart == expected)
        #expect(sent.windowEnd == expected)
        #expect(sent.precision == .day)
        #expect(sent.selection?.kind == .month)
        #expect(sent.selection?.year == calendar.component(.year, from: lateEvening))
        #expect(sent.selection?.month == calendar.component(.month, from: lateEvening))
        #expect(sent.selection?.portion == .date)
        #expect(sent.selection?.day == calendar.component(.day, from: lateEvening))
        #expect(sent.dueAt == nil)
        #expect(sent.subjectKind == .family)
        #expect(sent.guideId == nil)
        #expect(sent.memberIds.isEmpty)
    }

    @Test("a day that already ended is refused before any request is built")
    func refusesEndedDay() throws {
        let today = try civilDay(2026, 11, 30)
        let twoDaysAgo = try civilDay(2026, 11, 28)
        let built = ExactTodoCaptureDecision.request(
            title: "Dentist appointment", day: twoDaysAgo, calendar: calendar, today: today
        )
        guard case .refusedPastWindow = built else {
            Issue.record("an ended day must be refused on the client, got \(built)")
            return
        }
    }

    @Test("a day that has not ended still builds the create")
    func buildsDayThatHasNotEnded() throws {
        let today = try civilDay(2026, 11, 30)
        let tomorrow = try civilDay(2026, 12, 1)
        let expected = tomorrow.isoDateString(in: calendar.timeZone)
        let built = ExactTodoCaptureDecision.request(
            title: "Dentist appointment", day: tomorrow, calendar: calendar, today: today
        )
        guard case let .ready(request) = built else {
            Issue.record("a day that has not ended must build the create, got \(built)")
            return
        }
        #expect(request.windowStart == expected)
        #expect(request.windowEnd == expected)
        #expect(request.selection?.portion == .date)
    }

    @Test("an exact day that is today is still created")
    func keepsToday() throws {
        let today = try civilDay(2026, 11, 30)
        let built = ExactTodoCaptureDecision.request(
            title: "Dentist appointment", day: today, calendar: calendar, today: today
        )
        guard case .ready = built else {
            Issue.record("a day that has not ended must build the create, got \(built)")
            return
        }
    }

    @Test("the queued dialog does not claim a save")
    func queuedTextIsNotASave() throws {
        let day = try civilDay(2026, 11, 30)
        let queued = ExactTodoCaptureText.queued(title: "Dentist appointment", spoken: "dentist")
        let saved = ExactTodoCaptureText.saved(
            title: "Dentist appointment", day: day, spoken: "dentist"
        )
        #expect(queued != saved)
        #expect(queued.contains("Dentist appointment"))
        #expect(!queued.hasPrefix("Saved"))
    }

    @Test("an acknowledged create speaks the saved line")
    func acknowledgedTextSaysSaved() throws {
        let day = try civilDay(2026, 11, 30)
        let reply = ExactTodoCaptureDecision.reply(
            for: .acknowledged, title: "Dentist appointment", day: day, spoken: "dentist"
        )
        #expect(reply == ExactTodoCaptureText.saved(
            title: "Dentist appointment", day: day, spoken: "dentist"
        ))
    }

    @Test("a rejected create speaks the failure line")
    func rejectedTextIsFailure() throws {
        let day = try civilDay(2026, 11, 30)
        let reply = ExactTodoCaptureDecision.reply(
            for: .rejected, title: "Dentist appointment", day: day, spoken: "dentist"
        )
        #expect(reply == ExactTodoCaptureText.failed(spoken: "dentist"))
    }

    @Test("a valid exact day is handed to the capture and answered as queued")
    func validDayIsQueued() async throws {
        let recorder = ExactDayRecordingCapture()
        let previous = FuzzyTodoCaptureRuntime.capture
        FuzzyTodoCaptureRuntime.capture = recorder
        defer { FuzzyTodoCaptureRuntime.capture = previous }

        let today = try civilDay(2026, 11, 30)
        let tomorrow = try civilDay(2026, 12, 1)
        guard case let .ready(request) = ExactTodoCaptureDecision.request(
            title: "Dentist appointment", day: tomorrow, calendar: calendar, today: today
        ) else {
            Issue.record("tomorrow must build the create")
            return
        }
        let state = try await FuzzyTodoCaptureRuntime.submitReportingServer(request)
        #expect(state == .queued)
        #expect(recorder.requests.count == 1)
        let reply = ExactTodoCaptureDecision.reply(
            for: .queued, title: "Dentist appointment", day: tomorrow, spoken: "dentist"
        )
        #expect(!reply.hasPrefix("Saved"))
    }

    @Test("the refusal dialog says the day passed and never claims a save")
    func refusalTextIsHonest() throws {
        let day = try civilDay(2026, 11, 30)
        let refused = ExactTodoCaptureText.refusedPastWindow(day: day, spoken: "dentist")
        #expect(!refused.contains("Saved"))
    }

#if compiler(>=6.4)
    // The wrapper reads AppClock.device, so these dates are a century from any gate run.
    @Test("the tool refuses a past day and queues a future one through perform")
    @available(iOS 27.3, *)
    func performRefusesPastDayAndQueuesFutureDay() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let past = try #require(calendar.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: 12)))
        let future = try #require(calendar.date(from: DateComponents(year: 2099, month: 1, day: 1, hour: 12)))
        let previous = FuzzyTodoCaptureRuntime.capture
        defer { FuzzyTodoCaptureRuntime.capture = previous }

        let pastRecorder = ExactDayRecordingCapture()
        FuzzyTodoCaptureRuntime.capture = pastRecorder
        let pastIntent = CaptureExactTodoToolIntent()
        pastIntent.taskTitle = "Dentist appointment"
        pastIntent.day = past
        _ = try await pastIntent.perform()
        #expect(pastRecorder.requests.isEmpty)

        let futureRecorder = ExactDayRecordingCapture()
        FuzzyTodoCaptureRuntime.capture = futureRecorder
        let futureIntent = CaptureExactTodoToolIntent()
        futureIntent.taskTitle = "Dentist appointment"
        futureIntent.day = future
        _ = try await futureIntent.perform()
        #expect(futureRecorder.requests.count == 1)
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
