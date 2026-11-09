import Foundation
import Testing
@testable import Parentodo

@Suite("Bare month portions")
struct FuzzyTodoBarePortionTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    @Test("a bare early portion after a month word keeps the range")
    func bareEarlyPortionResolves() throws {
        let today = date(2026, 11, 8)
        let plan = try FuzzyTodoPhrase.parse(
            "다음달 초에 병원 예약 잡아줘",
            today: today,
            calendar: calendar
        )

        #expect(plan.title == "병원 예약")
        guard case let .month(year, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2026)
        #expect(month == 12)
        #expect(portion == .early)

        let request = FuzzyTodoPhrase.request(for: plan, today: today, calendar: calendar)
        #expect(request.windowStart == "2026-12-01")
        #expect(request.windowEnd == "2026-12-10")
    }

    @Test("a bare portion glued to the month word also resolves")
    func gluedBarePortionResolves() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "다음달초에 병원 예약 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan.title == "병원 예약")
        guard case let .month(_, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(month == 12)
        #expect(portion == .early)
    }

    @Test("a bare syllable inside a word is not a portion")
    func bareSyllableInsideWordIsNotAPortion() {
        #expect(throws: FuzzyTodoPhraseError.self) {
            try FuzzyTodoPhrase.parse(
                "초등학교 준비 추가해줘",
                today: date(2026, 11, 8),
                calendar: calendar
            )
        }
    }

    @Test("a sentence that starts with the portion word keeps it")
    func portionWordInsideSentenceIsNotAPortion() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "이번 달 말이 지나면 병원 예약 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        guard case let .month(_, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(month == 11)
        #expect(portion == .all)
        #expect(plan.title.contains("말이"))
    }

    @Test("a bare late portion with a particle still resolves")
    func bareLatePortionWithParticleResolves() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "다음달 말에 병원 예약 잡아줘",
            today: date(2026, 11, 8),
            calendar: calendar
        )

        guard case let .month(_, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(month == 12)
        #expect(portion == .late)
    }
}
