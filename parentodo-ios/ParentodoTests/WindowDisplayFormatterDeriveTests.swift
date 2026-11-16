import Testing
import Foundation
@testable import Parentodo

@Suite("WindowDisplayFormatter.derivePattern")
struct DerivePatternTests {

    @Test("Day precision → exactDate")
    func dayPrecision() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-11-25", windowEnd: "2026-11-25", precision: .day
        )
        #expect(p == .exactDate(year: 2026, month: 11, day: 25))
    }

    @Test("Year precision → yearOnly")
    func yearPrecision() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2027-01-01", windowEnd: "2027-12-31", precision: .year
        )
        #expect(p == .yearOnly(year: 2027))
    }

    @Test("Month precision, same month → singleMonth")
    func singleMonth() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-10-01", windowEnd: "2026-10-31", precision: .month
        )
        #expect(p == .singleMonth(year: 2026, month: 10))
    }

    @Test("Month precision, different months → monthRange")
    func monthRange() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-05-01", windowEnd: "2026-06-30", precision: .month
        )
        #expect(p == .monthRange(year: 2026, startMonth: 5, endMonth: 6))
    }

    @Test("Week precision → weekOfMonth with correct week number")
    func weekOfMonth() {
        // day 8 → (8-1)/7+1 = 2nd week
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2027-05-08", windowEnd: "2027-05-14", precision: .week
        )
        #expect(p == .weekOfMonth(year: 2027, month: 5, week: 2))
    }

    @Test("Week precision, day 1 → 1st week")
    func weekOfMonthFirstWeek() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-09-01", windowEnd: "2026-09-07", precision: .week
        )
        #expect(p == .weekOfMonth(year: 2026, month: 9, week: 1))
    }

    @Test("Period precision, 5 days → periodDays")
    func periodDays() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-11-25", windowEnd: "2026-11-29", precision: .period
        )
        #expect(p == .periodDays(year: 2026, month: 11, day: 25, days: 5))
    }

    @Test("Period precision, 14 days → periodWeeks(2)")
    func periodWeeks() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2027-01-06", windowEnd: "2027-01-19", precision: .period
        )
        #expect(p == .periodWeeks(year: 2027, month: 1, day: 6, weeks: 2))
    }

    @Test("Period precision, 7 days → periodWeeks(1)")
    func periodOneWeek() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-05-10", windowEnd: "2026-05-16", precision: .period
        )
        #expect(p == .periodWeeks(year: 2026, month: 5, day: 10, weeks: 1))
    }

    @Test("Period precision, 10 days → periodDays (not divisible by 7)")
    func periodTenDays() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-08-15", windowEnd: "2026-08-24", precision: .period
        )
        #expect(p == .periodDays(year: 2026, month: 8, day: 15, days: 10))
    }

    @Test("MonthPortion precision, day 1 → early")
    func monthPortionEarly() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-10-01", windowEnd: "2026-10-10", precision: .monthPortion
        )
        #expect(p == .monthPortion(year: 2026, month: 10, portion: .early))
    }

    @Test("MonthPortion precision, day 11 → mid")
    func monthPortionMid() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-10-11", windowEnd: "2026-10-20", precision: .monthPortion
        )
        #expect(p == .monthPortion(year: 2026, month: 10, portion: .mid))
    }

    @Test("MonthPortion precision, day 21 → late")
    func monthPortionLate() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "2026-10-21", windowEnd: "2026-10-31", precision: .monthPortion
        )
        #expect(p == .monthPortion(year: 2026, month: 10, portion: .late))
    }

    @Test("Invalid ISO string → nil")
    func invalidInput() {
        let p = WindowDisplayFormatter.derivePattern(
            windowStart: "not-a-date", windowEnd: "2026-01-01", precision: .day
        )
        #expect(p == nil)
    }
}
