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
            func applyingAsSingleTodoOffset(to date: Date, calendar: Calendar) -> Date? { calendar.date(byAdding: self, to: date) }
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
        """, at: "Models/DataModelSchedulePolicy.swift"), 3)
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
            func civilNoon(of d: Date) -> Date? { date(byAdding: .month, value: 1, to: d) }
        }
        """, at: "Models/ScheduleResolver.swift"), 1)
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

    // Review round 3 B-1, and the lead's class fix: a date type is extended only in the helper file and in the members
    // the rule allows. A bare month or year inside a DateComponents extension is self.month.
    func testADateTypeExtensionOutsideTheHelperFileIsRefused() throws {
        XCTAssertEqual(try found("""
        extension DateComponents { mutating func bumpMonth() { month = (month ?? 0) + 1 } }
        extension Foundation.Calendar { func noon(_ d: Date) -> Date { d } }
        extension NSCalendar {}
        extension NSDateComponents {}
        extension Calendar.Component { var isMonth: Bool { self == .month } }
        """), 6)
    }

    func testANewMemberInAnAllowedExtensionIsRefused() throws {
        XCTAssertEqual(try found("""
        extension DateComponents {
            var usesOnlyTodoSchedulingFields: Bool { true }
            mutating func bumpMonth() { month = (month ?? 0) + 1 }
            mutating func bumpYear() { year! += 1 }
        }
        extension Calendar { func civilNoon(of d: Date) -> Date { d } }
        """, at: "Models/DataModelSchedulePolicy.swift"), 5)
        XCTAssertEqual(try found("""
        extension Calendar {
            static func gregorian(matching device: Calendar) -> Calendar { device }
            var tomorrow: Int { 1 }
            struct Helper {}
        }
        """, at: "Models/Calendar+Gregorian.swift"), 2)
    }

    func testBareWritesInADateComponentsExtensionOfTheHelperFileAreRefused() throws {
        XCTAssertEqual(try found("""
        extension DateComponents {
            mutating func bumpMonth() { month = (month ?? 0) + 1 }
            mutating func bumpYear() { year! += 1 }
            mutating func bumpEra() { bump(&era) }
            init(dayShadow: Int) { self.init(month: dayShadow) }
            func reads() -> Int? { combined(year, month) ?? era }
        }
        """, at: "Models/CivilMonthMath.swift"), 4)
    }

    // Review round 3 B-2: one type-name normalizer for parameters and results.
    func testPlaceholderAndUnitFunctionTypesAreRefusedInEverySpelling() throws {
        XCTAssertEqual(try found("""
        func moves(_ cal: Calendar) {
            let a: (_, Date, Bool) -> Foundation.Date? = cal.date
            let b: (_, Int, Date, Bool) -> Optional<Date> = cal.date
            let c: ((Calendar.Component), Int, Date, Bool) -> Date? = cal.date
            let d: (Swift.Optional<Foundation.DateComponents>, Date, Bool) -> Date? = cal.date
            let e: (_, Date, Bool) -> (Date)? = cal.date
        }
        """), 5)
    }

    // Review round 3 N-3 and N-4.
    func testForComponentAndAQualifiedInitAreRefused() throws {
        XCTAssertEqual(try found("""
        func moves(_ cal: Calendar, _ n: NSDateComponents, _ d: Date) {
            n.setValue(n.month + 1, forComponent: .month)
            _ = cal.nextDate(after: d, matching: Foundation.DateComponents.init(month: 2, day: 29), matchingPolicy: .nextTime)
        }
        """), 2)
    }

    // Review round 3 N-7: the app identifiers the lead kept legal, and reads in an allowed extension.
    func testAppIdentifiersAndAllowedMembersPass() throws {
        XCTAssertEqual(try found("""
        enum Period { case month(year: Int, month: Int) }
        struct Pick { var month: Int; var year: Int }
        func ok(_ y: Int, _ m: Int) -> Period {
            var p = Pick(month: m, year: y)
            p.month = m
            p.year = y
            return .month(year: y, month: m)
        }
        """), 0)
        XCTAssertEqual(try found("""
        extension DateComponents {
            func addingTodoSchedulingFields(_ other: DateComponents) -> DateComponents {
                var result = DateComponents()
                result.month = combined(month, other.month)
                result.year = combined(year, other.year)
                return result
            }
            private func combined(_ lhs: Int?, _ rhs: Int?) -> Int? { lhs }
        }
        """, at: "Models/DataModelSchedulePolicy.swift"), 0)
    }

    // Review round 4 self-check: a type spelled with backticks or an inner comment, and a placeholder result.
    func testBacktickCommentAndPlaceholderSpellingsAreRefused() throws {
        XCTAssertEqual(try found("""
        extension `DateComponents` { mutating func bumpMonth() { month = (month ?? 0) + 1 } }
        extension Foundation./* x */Calendar { func noon(_ d: Date) -> Date { d } }
        func moves(_ cal: Calendar, _ d: Date) {
            _ = cal.nextDate(after: d, matching: `DateComponents`(month: 2, day: 29), matchingPolicy: .nextTime)
            _ = cal.nextDate(after: d, matching: Foundation./* x */DateComponents(month: 2, day: 29), matchingPolicy: .nextTime)
            let g: (_, Date, Bool) -> _ = cal.date
            let h: (_, Date, Bool) -> `Date`? = cal.date
        }
        """), 7)
    }

    // Review round 4: an ownership specifier on a function-type parameter (B-1), and a conformance added to an allowed
    // extension (B-2).
    func testOwnershipSpecifiersAndAConformanceOnAnAllowedExtensionAreRefused() throws {
        XCTAssertEqual(try found("""
        func moves(_ cal: Calendar) {
            let a: (sending DateComponents, Date, Bool) -> Date? = cal.date
            let b: (__shared DateComponents, Date, Bool) -> Date? = cal.date
            let c: (borrowing Calendar.Component, Int, Date, Bool) -> Date? = cal.date
            let d: (__owned Calendar.Component, Int, Date, Bool) -> Date? = cal.date
        }
        """), 4)
        XCTAssertEqual(try found("""
        extension DateComponents: MonthBumpable {}
        """, at: "Models/DataModelSchedulePolicy.swift"), 1)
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
