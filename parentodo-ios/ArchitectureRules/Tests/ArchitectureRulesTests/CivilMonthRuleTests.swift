import XCTest
@testable import architecture_check

// CIVIL_MONTH_MATH (fix/app-civil-month-math, review round 1 of 5ee691af): every form here compiled and passed the
// text check that came before this rule.
final class CivilMonthRuleTests: XCTestCase {
    private func found(_ source: String, at path: String = "Models/Policy.swift") throws -> Int {
        count("CIVIL_MONTH_MATH", in: try violations(at: path, source))
    }

    // aeabffbf Models/DataModelSchedulePolicy.swift:177, ScheduleResolver.swift:28, ScheduleResolver+Resolution.swift:69:
    // the three F-1 sites, each a DateComponents value added by Foundation.
    func testTheF1SitesAreRefused() throws {
        XCTAssertEqual(try found("""
        extension DateComponents {
            func applying(to date: Date, calendar: Calendar) -> Date? { calendar.date(byAdding: self, to: date) }
        }
        func base(_ calendar: Calendar, _ rule: ScheduleRule, _ anchor: Date) -> Date? {
            calendar.date(
                byAdding: rule.distance,
                to: anchor
            )
        }
        func pastEnd(_ calendar: Calendar, _ duration: DateComponents, _ start: Date) -> Date {
            calendar.date(byAdding: duration, to: start) ?? start
        }
        """), 3)
    }

    func testMonthAndYearUnitsAreRefusedInEverySpelling() throws {
        XCTAssertEqual(try found("""
        func moves(_ cal: Calendar, _ ns: NSCalendar, _ d: Date, _ unit: Calendar.Component) {
            _ = cal.date(byAdding: .month, value: 1, to: d)
            _ = cal.date(byAdding: Calendar.Component.year, value: 1, to: d)
            _ = cal.date(byAdding: unit, value: 1, to: d)
            _ = cal.date(byAdding: DateComponents(year: 1), to: d)
            _ = ns.date(byAdding: .month, value: 1, to: d, options: [])
            _ = cal.date(byAdding: .era, value: 1, to: d)
            _ = cal.date(byAdding: .yearForWeekOfYear, value: 1, to: d)
        }
        """), 7)
    }

    func testCommentBacktickAndPluralFormsAreRefused() throws {
        XCTAssertEqual(try found("""
        func moves(_ cal: Calendar, _ d: Date) {
            _ = cal.date( // shift
                byAdding: .month, value: 1, to: d)
            _ = cal.`date`(byAdding: .month, value: 1, to: d)
            _ = cal.dates(byAdding: .month, value: 1, startingAt: d)
        }
        """), 3)
    }

    func testACallWithNoReceiverInsideACalendarExtensionIsRefused() throws {
        XCTAssertEqual(try found("""
        extension Calendar {
            func nextMonth(_ d: Date) -> Date? { date(byAdding: .month, value: 1, to: d) }
        }
        """), 1)
    }

    func testUnappliedReferencesAreRefused() throws {
        XCTAssertEqual(try found("""
        func moves(_ cal: Calendar, _ d: Date) {
            let f: (Calendar.Component, Int, Date, Bool) -> Date? = cal.date
            _ = f(.month, 1, d, false)
            let g = cal.date(byAdding:value:to:wrappingComponents:)
            _ = g(.month, 1, d, false)
        }
        """), 2)
    }

    func testMonthArithmeticInDateComponentsIsRefused() throws {
        XCTAssertEqual(try found("""
        func moves(_ cal: Calendar, _ d: Date, _ y: Int, _ m: Int) {
            var k = cal.dateComponents([.year, .month, .day], from: d)
            k.month = (k.month ?? 0) + 1
            k.year! += 1
            _ = cal.date(from: k)
            _ = cal.date(from: DateComponents(year: y, month: m + 1, day: 1))
            _ = DateComponents(year: y - 1)
        }
        """), 4)
    }

    func testMatchingAMonthIsRefused() throws {
        XCTAssertEqual(try found("""
        func next(_ cal: Calendar, _ d: Date) {
            _ = cal.nextDate(after: d, matching: DateComponents(month: 3, day: 1), matchingPolicy: .nextTime)
            cal.enumerateDates(startingAfter: d, matching: DateComponents(year: 2030), matchingPolicy: .nextTime) { _, _, _ in }
        }
        """), 2)
    }

    // Review round 2 of 1e617f9e (review-app-civil-month-r2.md): each form compiled and reported nothing.
    func testBaseLessInitSetValueAndRecurrenceRuleAreRefused() throws {
        XCTAssertEqual(try found("""
        func moves(_ cal: Calendar, _ d: Date, _ y: Int, _ m: Int) {
            _ = cal.date(from: .init(year: y, month: m + 1, day: 31))
            let k: DateComponents = .init(year: y, month: m + 1, day: 31)
            _ = cal.date(from: k)
            var j = cal.dateComponents([.year, .month, .day], from: d)
            j.setValue(j.month! + 1, for: .month)
            _ = Calendar.RecurrenceRule(calendar: cal, frequency: .monthly).recurrences(of: d)
            _ = Calendar.RecurrenceRule.yearly(calendar: cal).recurrences(of: d)
        }
        """), 7)
    }

    func testTheOtherRoundTwoFormsAreRefused() throws {
        XCTAssertEqual(try found("""
        extension DateComponents { init(dayShadow: Int) { self.init(month: dayShadow) } }
        func moves(_ cal: Calendar, _ ns: NSCalendar, _ d: Date, _ y: Int, _ m: Int) {
            let g: (Foundation.Calendar.Component, Int, Date, Bool) -> Date? = cal.date
            let h: (_, Date, Bool) -> Date? = cal.date
            _ = ns.date(era: 1, year: y, month: m + 1, day: 31, hour: 0, minute: 0, second: 0, nanosecond: 0)
            var k = cal.dateComponents([.year, .month, .day], from: d)
            k.month = k.month!.advanced(by: 1)
            (k.year, k.month) = (k.year, k.month! + 1)
            k[keyPath: \\.month] = k.month! + 1
            _ = cal.dates(byMatching: DateComponents(month: 2, day: 29), startingAt: d)
        }
        """), 9)
    }

    func testANewFunctionInTheHelperFileIsRefused() throws {
        XCTAssertEqual(try found("""
        extension Calendar {
            func addingCivilMonths(_ months: Int, to date: Date) -> Date? { self.date(byAdding: .month, value: months, to: date) }
            func wrapper(_ d: Date) -> Date? { date(byAdding: .month, value: 1, to: d) }
        }
        """, at: "Models/CivilMonthMath.swift"), 1)
    }

    func testDaysWeeksReadsConstructionAndTheHelperPass() throws {
        XCTAssertEqual(try found("""
        // cal.date(byAdding: .month, value: 1, to: d) in a comment
        func ok(_ cal: Calendar, _ d: Date, _ offset: DateComponents, _ y: Int, _ m: Int) {
            _ = cal.date(byAdding: .day, value: -1, to: d)
            _ = cal.date(byAdding: .weekOfYear, value: 1, to: d)
            _ = cal.date(byAdding: Calendar.Component.second, value: -1, to: d)
            _ = cal.date(byAdding: DateComponents(day: 3), to: d)
            _ = cal.civilDate(byAdding: offset, to: d)
            _ = cal.addingCivilMonths(-1, to: d)
            _ = cal.date(from: DateComponents(year: y, month: m, day: 1))
            _ = cal.dateComponents([.year, .month], from: d)
            _ = cal.component(.month, from: d)
            _ = cal.isDate(d, equalTo: d, toGranularity: .month)
            _ = cal.nextDate(after: d, matching: DateComponents(hour: 9, minute: 0), matchingPolicy: .nextTime)
            _ = DateComponents(month: -1)
            _ = "cal.date(byAdding: .month, value: 1, to: d)"
        }
        """), 0)
    }
}
