import Foundation
import Testing
@testable import Parentodo

@Suite("Briefing week bounds")
struct BriefingWeekBoundsTests {
    private static func calendar(firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    @Test("This Week is the Monday to Sunday that contains today, whatever the first weekday",
          arguments: [1, 2, 7])
    func weekContainsToday(firstWeekday: Int) throws {
        let calendar = Self.calendar(firstWeekday: firstWeekday)
        // Monday 2026-11-09 through Sunday 2026-11-15.
        for day in 9...15 {
            let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 10)))
            let bounds = BriefingScheduler.weekBounds(for: today, calendar: calendar)
            #expect(bounds.monday.isoDateString == "2026-11-09", "day \(day) monday=\(bounds.monday.isoDateString)")
            #expect(bounds.sunday.isoDateString == "2026-11-15", "day \(day) sunday=\(bounds.sunday.isoDateString)")
        }
    }
}
