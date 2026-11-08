import Foundation
import Testing
@testable import Parentodo

@Suite("Fuzzy todo capture") @MainActor
struct FuzzyTodoCaptureTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    private func makeStore(mockRepo: MockTodoRepository) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: mockRepo)
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            )
        ]
        return store
    }

    @Test("next month mid keeps the month portion window")
    func nextMonthMidKeepsPortion() throws {
        let today = date(2026, 11, 8)
        let plan = try FuzzyTodoPhrase.parse(
            "다음달 중순에 노재 만날거니까 일정 잡아줘",
            today: today,
            calendar: calendar
        )

        #expect(plan.title == "노재 만날거니까")
        #expect(plan.year == 2026)
        #expect(plan.month == 12)
        #expect(plan.portion == .mid)

        let request = FuzzyTodoPhrase.request(for: plan, today: today, calendar: calendar)

        #expect(request.windowStart == "2026-12-11")
        #expect(request.windowEnd == "2026-12-20")
        #expect(request.precision == .monthPortion)
        #expect(request.selection?.kind == .month)
        #expect(request.selection?.year == 2026)
        #expect(request.selection?.month == 12)
        #expect(request.selection?.portion == .mid)
        #expect(request.dueAt == nil)
        #expect(request.guideId == nil)
        #expect(request.subjectKind == .family)
        #expect(request.today == "2026-11-08")
        #expect(request.firstWeekday == calendar.firstWeekday)
    }

    @Test("this month late resolves from the spoken phrase")
    func thisMonthLateResolves() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "이번 달 하순에 병원 예약 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "병원 예약")
        #expect(plan.year == 2026)
        #expect(plan.month == 11)
        #expect(plan.portion == .late)
    }

    @Test("a spoken year word wins over the current year")
    func relativeYearIsRespected() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "내년 12월 중순에 노재 만날거니까 일정 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.year == 2027)
        #expect(plan.month == 12)
        #expect(plan.portion == .mid)
        #expect(plan.title == "노재 만날거니까")
    }

    @Test("a portion affix does not leak into the title")
    func portionAffixIsStripped() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "다음달 중순경에 노재 만날거니까 일정 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.portion == .mid)
        #expect(plan.title == "노재 만날거니까")
    }

    @Test("a month without a year asks instead of guessing")
    func explicitMonthWithoutYearAsks() throws {
        do {
            _ = try FuzzyTodoPhrase.parse(
                "10월 중순에 노재 만날거니까 일정 잡아줘",
                today: date(2026, 11, 8),
                calendar: calendar
            )
            Issue.record("expected a missing year")
        } catch let error as FuzzyTodoPhraseError {
            guard case .missingYear(let month, let portion, let title) = error else {
                Issue.record("unexpected error: \(error)")
                return
            }
            #expect(month == 10)
            #expect(portion == .mid)
            #expect(title == "노재 만날거니까")
        }
    }

    @Test("a title over 200 characters is rejected by the existing validator")
    func longTitleIsRejected() async throws {
        let store = makeStore(mockRepo: MockTodoRepository())
        store.familyId = "family-1"
        let plan = FuzzyTodoCapturePlan(
            title: String(repeating: "가", count: 201),
            year: 2026,
            month: 12,
            portion: .mid
        )

        await #expect(throws: (any Error).self) {
            try await store.createCustomTodos(
                request: FuzzyTodoPhrase.request(
                    for: plan,
                    today: date(2026, 11, 8),
                    calendar: calendar
                )
            )
        }
    }

    @Test("the intent hands the captured window to the app")
    func intentHandsCapturedWindowToTheApp() async throws {
        let recorder = RecordingCapture()
        let previous = FuzzyTodoCaptureRuntime.capture
        FuzzyTodoCaptureRuntime.capture = recorder
        defer { FuzzyTodoCaptureRuntime.capture = previous }

        let intent = CaptureFuzzyTodoIntent()
        intent.request = "다음달 중순에 노재 만날거니까 일정 잡아줘"

        _ = try await intent.perform()

        let request = try #require(recorder.requests.first)
        let expected = try FuzzyTodoPhrase.parse(
            intent.request,
            today: .now,
            calendar: .current
        )
        #expect(recorder.requests.count == 1)
        #expect(request.title == "노재 만날거니까")
        #expect(request.selection?.kind == .month)
        #expect(request.selection?.portion == .mid)
        #expect(request.selection?.month == expected.month)
        #expect(request.precision == .monthPortion)
        #expect(request.windowEnd.hasSuffix("-20"))
    }
}

@MainActor
private final class RecordingCapture: FuzzyTodoCapturing {
    var requests: [CustomTodoCreationRequest] = []

    func prepareForSiriCapture() async {}

    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {
        requests.append(request)
    }
}
