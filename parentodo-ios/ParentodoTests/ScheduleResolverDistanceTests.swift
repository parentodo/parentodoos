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


@Suite("ScheduleResolver distance with month precision")
struct DistanceMonthPrecisionTests {

    @Test("US school: distance {year:8, month:-1} resolves August before September entry")
    func usAugustBeforeEntry() {
        // US CA: entry Sep 1, 2018. distance year:8, month:-1 → base = Aug 1, 2026
        let anchor = makeDate(year: 2018, month: 9, day: 1)
        let augRule = ScheduleRule(
            distance: DateComponents(year: 8, month: -1),
            target: DateComponents(day: 15),
            windowDuration: .components(DateComponents(day: 10))
        )
        let sepRule = ScheduleRule(
            distance: DateComponents(year: 8),
            target: DateComponents(day: 10),
            windowDuration: .components(DateComponents(day: 14))
        )

        let aug = ScheduleResolver.resolve(anchor: anchor, rule: augRule)
        let sep = ScheduleResolver.resolve(anchor: anchor, rule: sepRule)

        #expect(aug.windowStart == "2026-08-15")
        #expect(sep.windowStart == "2026-09-10")
        #expect(aug.windowStart < sep.windowStart, "August should be before September")
    }

    @Test("KR school: distance {year:2, month:11} resolves February to next calendar year")
    func krFebruaryEndOfYear() {
        // KR: entry Mar 1, 2027. distance year:2, month:11 → base = Feb 1, 2030
        let anchor = makeDate(year: 2027, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2, month: 11),
            target: DateComponents(day: 11),
            windowDuration: .components(DateComponents(day: 10))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.windowStart == "2030-02-11")
    }

    @Test("JP school: distance {year:0, month:-1} resolves March prep before April entry")
    func jpMarchPrepBeforeEntry() {
        // JP: entry Apr 1, 2026. distance year:0, month:-1 → base = Mar 1, 2026
        let anchor = makeDate(year: 2026, month: 4, day: 1)
        let prepRule = ScheduleRule(
            distance: DateComponents(year: 0, month: -1),
            target: DateComponents(day: 1),
            windowDuration: .components(DateComponents(day: 20))
        )
        let ceremonyRule = ScheduleRule(
            distance: DateComponents(year: 0, month: 11),
            target: DateComponents(day: 24)
        )

        let prep = ScheduleResolver.resolve(anchor: anchor, rule: prepRule)
        let ceremony = ScheduleResolver.resolve(anchor: anchor, rule: ceremonyRule)

        // Buy uniform: March 2026 (before entry)
        #expect(prep.windowStart == "2026-03-01")
        // End-of-year ceremony: March 2027 (after full school year)
        #expect(ceremony.windowStart == "2027-03-24")
    }

    @Test("Negative month distance: base correctly shifts backward")
    func negativeMonthDistance() {
        let anchor = makeDate(year: 2020, month: 9, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 5, month: -2),
            target: DateComponents(day: 10)
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // Sep 1 + 5 years - 2 months = Jul 1, 2025. Forward for day:10 → Jul 10.
        #expect(result.windowStart == "2025-07-10")
    }
}

// MARK: - Anchor Resolution Tests

@Suite("ScheduleResolver.derivePrecision")
struct DerivePrecisionTests {

    @Test("nil duration → day")
    func nilIsDayPrecision() {
        #expect(ScheduleResolver.derivePrecision(windowDuration: nil) == .day)
    }

    @Test("7 days → week")
    func sevenDaysIsWeek() {
        #expect(ScheduleResolver.derivePrecision(windowDuration: .components(DateComponents(day: 7))) == .week)
    }

    @Test("10 days → period")
    func tenDaysIsPeriod() {
        #expect(ScheduleResolver.derivePrecision(windowDuration: .components(DateComponents(day: 10))) == .period)
    }

    @Test("1 month → month")
    func oneMonthIsMonth() {
        #expect(ScheduleResolver.derivePrecision(windowDuration: .components(DateComponents(month: 1))) == .month)
    }

    @Test("1 year → year")
    func oneYearIsYear() {
        #expect(ScheduleResolver.derivePrecision(windowDuration: .components(DateComponents(year: 1))) == .year)
    }

    @Test("portion early → monthPortion")
    func portionEarlyIsMonthPortion() {
        #expect(ScheduleResolver.derivePrecision(windowDuration: .portion(.early)) == .monthPortion)
    }

    @Test("portion mid → monthPortion")
    func portionMidIsMonthPortion() {
        #expect(ScheduleResolver.derivePrecision(windowDuration: .portion(.mid)) == .monthPortion)
    }

    @Test("portion late → monthPortion")
    func portionLateIsMonthPortion() {
        #expect(ScheduleResolver.derivePrecision(windowDuration: .portion(.late)) == .monthPortion)
    }
}

// MARK: - Date ISO String Tests
