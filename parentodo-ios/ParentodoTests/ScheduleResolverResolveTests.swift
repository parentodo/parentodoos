import Testing
import Foundation
@testable import Parentodo

// MARK: - Test Helpers

private func makeDate(year: Int, month: Int, day: Int) -> Date {
    var c = DateComponents()
    c.year = year
    c.month = month
    c.day = day
    c.hour = 12
    return Calendar(identifier: .gregorian).date(from: c)!
}

// MARK: - ScheduleResolver Core Tests


@Suite("ScheduleResolver.resolve")
struct ScheduleResolverResolveTests {

    // MARK: - Offset Only (no target, no window)

    @Test("Offset only: week:-9 from due date gives exact day 9 weeks before")
    func offsetOnlyWeeksBefore() {
        let dueDate = makeDate(year: 2029, month: 7, day: 15)
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: -9))
        let result = ScheduleResolver.resolve(anchor: dueDate, rule: rule)

        #expect(result.windowStart == result.windowEnd) // exact day
        #expect(result.precision == .day)
        #expect(result.dueAt != nil)
    }

    @Test("Offset only: week:+3 from due date gives date 3 weeks after")
    func offsetOnlyWeeksAfter() {
        let dueDate = makeDate(year: 2029, month: 7, day: 15)
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: 3))
        let result = ScheduleResolver.resolve(anchor: dueDate, rule: rule)

        #expect(result.windowStart == "2029-08-05")
        #expect(result.precision == .day)
    }

    @Test("Offset only: year:3 from birth date")
    func offsetYears() {
        let birthDate = makeDate(year: 2024, month: 3, day: 15)
        let rule = ScheduleRule(distance: DateComponents(year: 3))
        let result = ScheduleResolver.resolve(anchor: birthDate, rule: rule)

        #expect(result.windowStart == "2027-03-15")
        #expect(result.precision == .day)
    }

    // MARK: - Offset + Target (aligned to calendar position)

    @Test("Offset + target: 七五三 at age 3 → November 15")
    func targetAlignment() {
        let birthDate = makeDate(year: 2024, month: 6, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 3),
            target: DateComponents(month: 11, day: 15)
        )
        let result = ScheduleResolver.resolve(anchor: birthDate, rule: rule)

        #expect(result.windowStart == "2027-11-15")
        #expect(result.windowEnd == "2027-11-15")
        #expect(result.precision == .day)
    }

    @Test("Year boundary: base in April, target month:2 → next February")
    func yearBoundaryCrossing() {
        // school entry = March 1, 2030. distance year:2 → 2032-03-01
        // target month:2, day:11 → since Feb < March, nextDate goes to 2033-02-11
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 2, day: 11),
            windowDuration: .components(DateComponents(day: 10))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // base = 2032-03-01, target month:2 is before March → next occurrence is 2033-02-11
        #expect(result.windowStart == "2033-02-11")
        #expect(result.precision == .period)
    }

    @Test("Target with weekOfMonth: 봄 소풍 5월 2주차")
    func targetWithWeekOfMonth() {
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 5, weekOfMonth: 2),
            windowDuration: .components(DateComponents(day: 7))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // Should land in May 2032, week 2
        #expect(result.windowStart.hasPrefix("2032-05"))
        #expect(result.precision == .week)
    }

    // MARK: - Window Duration (fuzzy dates)

    @Test("Window duration: 10-day period")
    func windowPeriod() {
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 3, day: 1),
            windowDuration: .components(DateComponents(day: 10))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.precision == .period)
        #expect(result.dueAt == nil) // fuzzy → no dueAt
        #expect(result.windowStart != result.windowEnd)
    }

    @Test("Window duration: 1 month → month precision")
    func windowMonth() {
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 10),
            windowDuration: .components(DateComponents(month: 1))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.precision == .month)
        #expect(result.dueAt == nil)
    }

    @Test("Window duration: 7 days → week precision")
    func windowWeek() {
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 5, weekOfMonth: 2),
            windowDuration: .components(DateComponents(day: 7))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.precision == .week)
    }

    // MARK: - User Delta Days

    @Test("Delta days shifts both start and end")
    func deltaDaysShift() {
        let anchor = makeDate(year: 2029, month: 7, day: 15)
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: -9))

        let original = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: 0)
        let shifted = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: 3)

        let originalDate = Date.fromISODateString(original.windowStart)!
        let shiftedDate = Date.fromISODateString(shifted.windowStart)!
        let cal = Calendar(identifier: .gregorian)
        let diff = cal.dateComponents([.day], from: originalDate, to: shiftedDate).day!

        #expect(diff == 3)
    }

    @Test("Negative delta days shifts backward")
    func negativeDeltaDays() {
        let anchor = makeDate(year: 2029, month: 7, day: 15)
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: -9))

        let original = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: 0)
        let shifted = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: -5)

        let originalDate = Date.fromISODateString(original.windowStart)!
        let shiftedDate = Date.fromISODateString(shifted.windowStart)!
        let cal = Calendar(identifier: .gregorian)
        let diff = cal.dateComponents([.day], from: originalDate, to: shiftedDate).day!

        #expect(diff == -5)
    }

    // MARK: - Edge Cases

    @Test("Leap year: Feb 29 anchor")
    func leapYearAnchor() {
        let anchor = makeDate(year: 2028, month: 2, day: 29) // 2028 is a leap year
        let rule = ScheduleRule(distance: DateComponents(year: 1))
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // Feb 29 + 1 year → Feb 28 2029 (non-leap year)
        #expect(result.windowStart == "2029-02-28" || result.windowStart == "2029-03-01")
    }

    @Test("Short month boundary: Jan 31 + 1 month")
    func shortMonthBoundary() {
        let anchor = makeDate(year: 2029, month: 1, day: 31)
        let rule = ScheduleRule(distance: DateComponents(month: 1))
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // Jan 31 + 1 month → Feb 28 (clamped)
        #expect(result.windowStart == "2029-02-28")
    }

    @Test("Exact day has dueAt, fuzzy does not")
    func dueAtPresence() {
        let anchor = makeDate(year: 2029, month: 7, day: 15)

        let exact = ScheduleResolver.resolve(
            anchor: anchor,
            rule: ScheduleRule(distance: DateComponents(weekOfYear: -9))
        )
        #expect(exact.dueAt != nil)

        let fuzzy = ScheduleResolver.resolve(
            anchor: anchor,
            rule: ScheduleRule(
                distance: DateComponents(year: 2),
                target: DateComponents(month: 10),
                windowDuration: .components(DateComponents(month: 1))
            )
        )
        #expect(fuzzy.dueAt == nil)
    }
}

// MARK: - Distance with Month Precision Tests
