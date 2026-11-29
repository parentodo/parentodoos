import Testing
import Foundation
@testable import Parentodo

@Suite struct DateSelectionTests {

    // MARK: - Calendar fixture (일요일 시작)

    // Use default calendar (matches DateSelection + isoDateString behavior)
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 1 // Sunday
        return cal
    }

    // MARK: - Past window rule (SR-074, Q-01)

    @Test func aWindowEndingTodayIsKeptAndOneEndingYesterdayIsRefused() {
        #expect(DateSelection.endsBeforeToday(windowEnd: "2026-11-19", today: "2026-11-20"))
        #expect(DateSelection.endsBeforeToday(windowEnd: "2026-11-20", today: "2026-11-20") == false)
        #expect(DateSelection.endsBeforeToday(windowEnd: "2026-12-01", today: "2026-11-20") == false)
        #expect(DateSelection.endsBeforeToday(windowEnd: "2025-12-31", today: "2026-01-01"))
    }

    @Test func onlyANewOrChangedPastWindowIsRefused() {
        let stored = DateSelection.WindowKey(start: "2026-11-01", end: "2026-11-10", precision: "monthPortion")
        let dayInside = DateSelection.WindowKey(start: "2026-11-05", end: "2026-11-05", precision: "day")
        let later = DateSelection.WindowKey(start: "2026-11-21", end: "2026-11-30", precision: "monthPortion")

        #expect(DateSelection.refusesWindow(stored, stored: nil, today: "2026-11-20"))
        #expect(DateSelection.refusesWindow(stored, stored: stored, today: "2026-11-20") == false)
        #expect(DateSelection.refusesWindow(dayInside, stored: stored, today: "2026-11-20"))
        let sameEnd = DateSelection.WindowKey(start: "2026-11-10", end: "2026-11-10", precision: "day")
        #expect(DateSelection.refusesWindow(sameEnd, stored: stored, today: "2026-11-20"))
        #expect(DateSelection.refusesWindow(later, stored: stored, today: "2026-11-20") == false)
    }

    @Test func anEndedPortionOfThisMonthIsNotSelectable() {
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 12))!
        func selectable(_ month: Int, _ portion: MonthPortionSelection) -> Bool {
            DateSelection.isSelectable(year: 2026, month: month, portion: portion, calendar: calendar, today: today)
        }

        #expect(selectable(11, .early) == false)
        #expect(selectable(11, .mid) == false)
        #expect(selectable(11, .late))
        #expect(selectable(11, .whole))
        #expect(selectable(11, .specificDate))
        #expect(selectable(10, .whole) == false)
    }

    // MARK: - Today / Tomorrow

    @Test func todayResolvesToDayPrecision() {
        let result = DateSelection.resolve(chip: .today, calendar: calendar)
        let todayStr = Date().isoDateString
        #expect(result.windowStart == todayStr)
        #expect(result.windowEnd == todayStr)
        #expect(result.precision == .day)
        #expect(result.dueAt != nil)
    }

    @Test func tomorrowResolvesToDayPrecision() {
        let result = DateSelection.resolve(chip: .tomorrow, calendar: calendar)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let tomorrowStr = tomorrow.isoDateString
        #expect(result.windowStart == tomorrowStr)
        #expect(result.windowEnd == tomorrowStr)
        #expect(result.precision == .day)
        #expect(result.dueAt != nil)
    }

    // MARK: - Week

    @Test func thisWeekResolvesToWeekPrecision() {
        let result = DateSelection.resolve(chip: .thisWeek, calendar: calendar)
        #expect(result.precision == .week)
        #expect(result.dueAt == nil)
        // windowStart should be a Sunday (firstWeekday = 1)
        let startDate = Date.fromISODateString(result.windowStart)!
        let weekday = calendar.component(.weekday, from: startDate)
        #expect(weekday == 1) // Sunday
        // windowEnd should be 6 days after windowStart (Saturday)
        let endDate = Date.fromISODateString(result.windowEnd)!
        let diff = calendar.dateComponents([.day], from: startDate, to: endDate).day!
        #expect(diff == 6)
    }

    @Test func nextWeekResolvesToWeekPrecision() {
        let result = DateSelection.resolve(chip: .nextWeek, calendar: calendar)
        let thisWeek = DateSelection.resolve(chip: .thisWeek, calendar: calendar)
        #expect(result.precision == .week)
        // nextWeek windowStart should be 7 days after thisWeek windowStart
        let thisStart = Date.fromISODateString(thisWeek.windowStart)!
        let nextStart = Date.fromISODateString(result.windowStart)!
        let diff = calendar.dateComponents([.day], from: thisStart, to: nextStart).day!
        #expect(diff == 7)
    }

    // MARK: - Month (whole)

    @Test func monthWholeResolvesToMonthPrecision() {
        let result = DateSelection.resolve(chip: .month(year: 2026, month: 5), portion: .whole, calendar: calendar)
        #expect(result.windowStart == "2026-05-01")
        #expect(result.windowEnd == "2026-05-31")
        #expect(result.precision == .month)
        #expect(result.dueAt == nil)
    }

    @Test func monthWholeDefaultWhenNoPortion() {
        let result = DateSelection.resolve(chip: .month(year: 2026, month: 5), calendar: calendar)
        #expect(result.precision == .month)
        #expect(result.windowStart == "2026-05-01")
    }

    // MARK: - Month Portions

    @Test func earlyMonthResolvesToMonthPortion() {
        let result = DateSelection.resolve(chip: .month(year: 2026, month: 5), portion: .early, calendar: calendar)
        #expect(result.windowStart == "2026-05-01")
        #expect(result.windowEnd == "2026-05-10")
        #expect(result.precision == .monthPortion)
        #expect(result.dueAt == nil)
    }

    @Test func midMonthResolvesToMonthPortion() {
        let result = DateSelection.resolve(chip: .month(year: 2026, month: 5), portion: .mid, calendar: calendar)
        #expect(result.windowStart == "2026-05-11")
        #expect(result.windowEnd == "2026-05-20")
        #expect(result.precision == .monthPortion)
    }

    @Test func lateMonthResolvesToMonthPortion() {
        let result = DateSelection.resolve(chip: .month(year: 2026, month: 5), portion: .late, calendar: calendar)
        #expect(result.windowStart == "2026-05-21")
        #expect(result.windowEnd == "2026-05-31")
        #expect(result.precision == .monthPortion)
    }

    // MARK: - February edge case

    @Test func lateFebruaryHandlesShortMonth() {
        let result = DateSelection.resolve(chip: .month(year: 2026, month: 2), portion: .late, calendar: calendar)
        #expect(result.windowStart == "2026-02-21")
        #expect(result.windowEnd == "2026-02-28")
        #expect(result.precision == .monthPortion)
    }

    @Test func wholeFebruaryHandlesShortMonth() {
        let result = DateSelection.resolve(chip: .month(year: 2026, month: 2), portion: .whole, calendar: calendar)
        #expect(result.windowStart == "2026-02-01")
        #expect(result.windowEnd == "2026-02-28")
    }

    // MARK: - Specific Date

    @Test func specificDateResolvesToDayPrecision() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 6
        comps.day = 15
        let date = calendar.date(from: comps)!
        let result = DateSelection.resolve(
            chip: .month(year: 2026, month: 6),
            portion: .specificDate,
            selectedDate: date,
            calendar: calendar
        )
        #expect(result.windowStart == "2026-06-15")
        #expect(result.windowEnd == "2026-06-15")
        #expect(result.precision == .day)
        #expect(result.dueAt != nil)
    }

    // MARK: - Month Chip Generation

    @Test func monthChipsDefaultGenerates12Months() {
        let chips = DateSelection.monthChips(calendar: calendar)
        #expect(chips.count >= 12)
    }

    @Test func monthChipsExpandsToGuideRange() {
        // Guide with todo ending in Dec 2027
        let chips = DateSelection.monthChips(guideMaxWindowEnd: "2027-12-15", calendar: calendar)
        // Should include months up to Dec 2027
        let lastChip = chips.last
        if case .month(let year, let month) = lastChip {
            #expect(year == 2027)
            #expect(month == 12)
        } else {
            Issue.record("Last chip should be a month")
        }
    }

    @Test func monthChipsIgnoreAGuideRangeThatEndedBeforeThisMonth() {
        let ended = DateSelection.monthChips(guideMaxWindowEnd: "2020-01-31", calendar: calendar)
        let unbounded = DateSelection.monthChips(calendar: calendar)
        #expect(ended == unbounded)
        #expect(ended.count == 12)
    }

    // MARK: - DateChipCategory display

    @Test func chipDisplayNames() {
        #expect(DateChipCategory.today.displayName(in: .current) == "Today")
        #expect(DateChipCategory.tomorrow.displayName(in: .current) == "Tomorrow")
        #expect(DateChipCategory.thisWeek.displayName(in: .current) == "This Week")
        #expect(DateChipCategory.nextWeek.displayName(in: .current) == "Next Week")
    }
}
