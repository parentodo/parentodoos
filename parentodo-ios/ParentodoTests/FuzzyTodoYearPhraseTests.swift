import Foundation
import Testing
@testable import Parentodo

@Suite("Year and missing title")
struct FuzzyTodoYearPhraseTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    @Test("a bare four digit year is consumed instead of reaching the title")
    func bareYearIsConsumed() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "10월 초순 김장 준비 2027",
            today: date(2026, 11, 9),
            calendar: calendar
        )

        #expect(plan.title == "김장 준비")
        guard case let .month(year, month, portion) = plan.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2027)
        #expect(month == 10)
        #expect(portion == .early)
    }

    @Test("a spoken command tail stays out of the title")
    func commandTailStaysOutOfTheTitle() throws {
        let plan = try FuzzyTodoPhrase.parse(
            "다음달 초순에 병원 예약해 줘",
            today: date(2026, 11, 9),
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
    }

    @Test("a period with no task asks for the task instead of the period")
    func periodWithoutTaskAsksForTask() {
        #expect(throws: FuzzyTodoPhraseError.missingTitle) {
            try FuzzyTodoPhrase.parse(
                "다음 달 중순",
                today: date(2026, 11, 9),
                calendar: calendar
            )
        }
    }
}
