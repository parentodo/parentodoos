import Foundation
import Testing
@testable import Parentodo

@Suite("Fuzzy todo capture", .serialized) @MainActor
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
        guard case let .month(year, month, portion) = plan.scope else {
            Issue.record("expected a month scope, got \(plan.scope)")
            return
        }
        #expect(year == 2026)
        #expect(month == 12)
        #expect(portion == .mid)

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

    @Test("a title that starts with a particle letter survives")
    func titleStartingWithAParticleLetterSurvives() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "다음 달 에어컨 청소 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "에어컨 청소")
        guard case let .month(_, month, _) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(month == 12)
    }

    @Test("this month late resolves from the spoken phrase")
    func thisMonthLateResolves() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "이번 달 하순에 병원 예약 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "병원 예약")
        guard case let .month(year, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2026)
        #expect(month == 11)
        #expect(portion == .late)
    }

    @Test("a spoken year word wins over the current year")
    func relativeYearIsRespected() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "내년 12월 중순에 노재 만날거니까 일정 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "노재 만날거니까")
        guard case let .month(year, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2027)
        #expect(month == 12)
        #expect(portion == .mid)
    }

    @Test("a portion affix does not leak into the title")
    func portionAffixIsStripped() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "다음달 중순경에 노재 만날거니까 일정 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "노재 만날거니까")
        guard case let .month(_, _, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(portion == .mid)
    }

    @Test("a week phrase keeps the week scope")
    func weekPhraseKeepsWeekScope() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "다음 주에 병원 예약 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "병원 예약")
        guard case let .week(kind) = plan.scope else {
            Issue.record("expected a week scope")
            return
        }
        #expect(kind == .nextWeek)

        let request = FuzzyTodoPhrase.request(for: plan, today: date(2026, 11, 8), calendar: calendar)
        #expect(request.selection?.kind == .nextWeek)
        #expect(request.precision == .week)

        let start = try #require(Date.fromISODateString(request.windowStart))
        let end = try #require(Date.fromISODateString(request.windowEnd))
        #expect(calendar.component(.weekday, from: start) == calendar.firstWeekday)
        #expect(calendar.dateComponents([.day], from: start, to: end).day == 6)
    }

    @Test("an English mid-month phrase resolves")
    func englishMidMonthResolves() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "mid December dentist",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "dentist")
        guard case let .month(year, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2026)
        #expect(month == 12)
        #expect(portion == .mid)
    }

    @Test("an English month keeps the year that follows it")
    func englishMonthKeepsTheYear() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "checkup in March 2027",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "checkup")
        guard case let .month(year, month, _) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2027)
        #expect(month == 3)
    }

    @Test("a Japanese phrase with particles resolves")
    func japanesePhraseResolves() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "来月の中旬に歯医者",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "歯医者")
        guard case let .month(year, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2026)
        #expect(month == 12)
        #expect(portion == .mid)
    }

    @Test("an ordinary noun that looks like a week token is not a date")
    func ordinaryNounsAreNotWeekTokens() {
        for phrase in ["금주 챌린지 시작 잡아줘", "차주 명의 변경 잡아줘"] {
            #expect(throws: FuzzyTodoPhraseError.self) {
                _ = try FuzzyTodoPhrase.parse(
                    phrase,
                    today: date(2026, 11, 8),
                    calendar: calendar
                )
            }
        }
    }

    @Test("an English portion word needs a month beside it")
    func englishPortionNeedsMonthContext() throws {
        let late = try FuzzyTodoPhrase.parse(
            "be late for school next month",
            today: date(2026, 11, 8),
            calendar: calendar
        )
        #expect(late.title == "be late for school")
        guard case let .month(_, month, portion) = late.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(month == 12)
        #expect(portion == .all)

        let midTerm = try FuzzyTodoPhrase.parse(
            "mid-term exam next month",
            today: date(2026, 11, 8),
            calendar: calendar
        )
        #expect(midTerm.title == "mid-term exam")
        guard case let .month(_, _, midPortion) = midTerm.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(midPortion == .all)
    }

    @Test("a year word glued to another kanji is not a year")
    func gluedYearWordIsRejected() {
        #expect(throws: FuzzyTodoPhraseError.self) {
            _ = try FuzzyTodoPhrase.parse(
                "今年度の予算を確認",
                today: date(2026, 11, 8),
                calendar: calendar
            )
        }
    }

    @Test("a Korean month number is read as a month")
    func koreanMonthNumberResolves() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "시월 중순에 노잼 만날 거니까 일정 잡아줘",
            today: date(2026, 3, 1),
            calendar: calendar
        )

        #expect(plan.title == "노잼 만날 거니까")
        guard case let .month(year, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2026)
        #expect(month == 10)
        #expect(portion == .mid)
    }

    @Test("a trailing noise word does not reach the title")
    func trailingNoiseWordIsDropped() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "다음 달 중순에 노제 만날 거니까 일정",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "노제 만날 거니까")
        guard case let .month(_, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(month == 12)
        #expect(portion == .mid)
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
            scope: .month(year: 2026, month: 12, portion: .mid)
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

        let request = "다음달 중순에 노재 만날거니까 일정 잡아줘"
        let plan = try FuzzyTodoPhrase.parse(request, today: .now)
        let outcome = await FuzzyTodoCaptureFlow.run(
            request,
            year: nil,
            isSupported: true,
            resolve: { _, _ in .success(plan) }
        )

        guard case .saved = outcome else {
            Issue.record("expected a save, got \(outcome)")
            return
        }
        let submitted = try #require(recorder.requests.first)
        let nextMonth = Calendar.current.date(byAdding: .month, value: 1, to: .now)
        let expectedMonth = nextMonth.map { Calendar.current.component(.month, from: $0) }

        #expect(recorder.requests.count == 1)
        #expect(submitted.title == "노재 만날거니까")
        #expect(submitted.selection?.kind == .month)
        #expect(submitted.selection?.portion == .mid)
        #expect(submitted.selection?.month == expectedMonth)
        #expect(submitted.precision == .monthPortion)
        #expect(submitted.windowEnd.hasSuffix("-20"))
    }

    @Test("a device without the on-device model refuses the capture")
    func deviceWithoutModelRefuses() async {
        let outcome = await FuzzyTodoCaptureFlow.run(
            "다음달 중순에 병원 예약 잡아줘",
            year: nil,
            isSupported: false
        )
        guard case .unsupported = outcome else {
            Issue.record("expected unsupported, got \(outcome)")
            return
        }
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
