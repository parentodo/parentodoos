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
        for day in 9...15 {
            let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 10)))
            let bounds = BriefingScheduler.weekBounds(for: today, calendar: calendar)
            #expect(bounds.monday.isoDateString == "2026-11-09", "day \(day) monday=\(bounds.monday.isoDateString)")
            #expect(bounds.sunday.isoDateString == "2026-11-15", "day \(day) sunday=\(bounds.sunday.isoDateString)")
        }
    }

    struct MidnightGapDay: Sendable, CustomTestStringConvertible {
        let zone: String
        let today: DateComponents
        let monday: String
        let sunday: String
        var testDescription: String { "\(zone) \(today.year!)-\(today.month!)-\(today.day!)" }
    }

    @Test("On a day whose local midnight is skipped by DST, the bounds are the parsed civil Monday and Sunday",
          arguments: [
              MidnightGapDay(zone: "America/Santiago", today: DateComponents(year: 2026, month: 9, day: 6, hour: 10),
                             monday: "2026-08-31", sunday: "2026-09-06"),
              MidnightGapDay(zone: "Africa/Cairo", today: DateComponents(year: 2026, month: 4, day: 24, hour: 10),
                             monday: "2026-04-20", sunday: "2026-04-26"),
          ])
    func midnightGapDay(gap: MidnightGapDay) throws {
        let timeZone = try #require(TimeZone(identifier: gap.zone))
        for firstWeekday in [1, 2, 7] {
            var calendar = Self.calendar(firstWeekday: firstWeekday)
            calendar.timeZone = timeZone
            let today = try #require(calendar.date(from: gap.today))
            let bounds = BriefingScheduler.weekBounds(for: today, calendar: calendar)
            let monday = try #require(NotificationCivilDate.parse(gap.monday, timeZone: timeZone))
            let sunday = try #require(NotificationCivilDate.parse(gap.sunday, timeZone: timeZone))
            #expect(bounds.monday == monday, "fw\(firstWeekday) monday=\(bounds.monday) parsed=\(monday)")
            #expect(bounds.sunday == sunday, "fw\(firstWeekday) sunday=\(bounds.sunday) parsed=\(sunday)")
            let todoEndingMonday = BriefingDateRange(start: monday, end: monday)
            #expect(BriefingScheduler.rangesOverlap(todoEndingMonday, BriefingDateRange(start: bounds.monday, end: bounds.sunday)),
                    "fw\(firstWeekday) a Todo ending on Monday stays in This Week")
        }
    }

    @Test("When this Monday's midnight is skipped by DST, a Todo on next Monday is in Next Week")
    func nextWeekAfterMidnightGapMonday() throws {
        let timeZone = try #require(TimeZone(identifier: "Asia/Tehran"))
        var calendar = Self.calendar(firstWeekday: 2)
        calendar.timeZone = timeZone
        let today = try #require(calendar.date(from: DateComponents(year: 2021, month: 3, day: 24, hour: 10)))
        let bounds = BriefingScheduler.weekBounds(for: today, calendar: calendar)
        let nextMonday = try #require(NotificationCivilDate.parse("2021-03-29", timeZone: timeZone))
        let context = BriefingWindowContext(
            todoRange: BriefingDateRange(start: nextMonday, end: nextMonday),
            todayStart: calendar.startOfDay(for: today),
            thisWeekRange: BriefingDateRange(start: bounds.monday, end: bounds.sunday),
            calendar: calendar
        )
        #expect(BriefingScheduler.matchingBriefingWindow(for: context) == .nextWeek,
                "this monday=\(bounds.monday) next monday parsed=\(nextMonday)")
    }
}
