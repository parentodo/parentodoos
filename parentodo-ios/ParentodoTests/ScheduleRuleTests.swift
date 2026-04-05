import Testing
import Foundation
@testable import Parentodo

// MARK: - ScheduleRule Tests

@Suite("ScheduleRule")
struct ScheduleRuleTests {

    @Test("Init with defaults uses gregorian and nil optional fields")
    func initDefaults() {
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: -9))
        #expect(rule.calendar == .gregorian)
        #expect(rule.target == nil)
        #expect(rule.windowDuration == nil)
    }

    @Test("Equatable: identical rules are equal")
    func equatable() {
        let a = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 3, day: 1),
            windowDuration: DateComponents(day: 10)
        )
        let b = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 3, day: 1),
            windowDuration: DateComponents(day: 10)
        )
        #expect(a == b)
    }

    @Test("Equatable: different rules are not equal")
    func notEquatable() {
        let a = ScheduleRule(distance: DateComponents(weekOfYear: -9))
        let b = ScheduleRule(distance: DateComponents(weekOfYear: -6))
        #expect(a != b)
    }

    @Test("Codable round-trip preserves all fields")
    func codableRoundTrip() throws {
        let rule = ScheduleRule(
            calendar: .gregorian,
            distance: DateComponents(year: 2),
            target: DateComponents(month: 5, weekOfMonth: 2),
            windowDuration: DateComponents(day: 7)
        )
        let data = try JSONEncoder().encode(rule)
        let decoded = try JSONDecoder().decode(ScheduleRule.self, from: data)
        #expect(decoded == rule)
    }

    @Test("Codable round-trip with nil optional fields")
    func codableNilFields() throws {
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: -9))
        let data = try JSONEncoder().encode(rule)
        let decoded = try JSONDecoder().decode(ScheduleRule.self, from: data)
        #expect(decoded == rule)
        #expect(decoded.target == nil)
        #expect(decoded.windowDuration == nil)
    }
}

// MARK: - Precision Tests

@Suite("Precision")
struct PrecisionTests {

    @Test("Raw values match expected strings")
    func rawValues() {
        #expect(Precision.day.rawValue == "day")
        #expect(Precision.week.rawValue == "week")
        #expect(Precision.period.rawValue == "period")
        #expect(Precision.month.rawValue == "month")
        #expect(Precision.year.rawValue == "year")
    }

    @Test("Codable round-trip")
    func codable() throws {
        for p in [Precision.day, .week, .period, .month, .year] {
            let data = try JSONEncoder().encode(p)
            let decoded = try JSONDecoder().decode(Precision.self, from: data)
            #expect(decoded == p)
        }
    }
}

// MARK: - AnchorType Tests

@Suite("AnchorType")
struct AnchorTypeTests {

    @Test("Raw values match Firestore field names")
    func rawValues() {
        #expect(AnchorType.birthDate.rawValue == "birth_date")
        #expect(AnchorType.dueDate.rawValue == "due_date")
        #expect(AnchorType.schoolEntryDate.rawValue == "school_entry_date")
    }
}

// MARK: - ResolvedWindow Tests

@Suite("ResolvedWindow")
struct ResolvedWindowTests {

    @Test("Equatable: same values are equal")
    func equatable() {
        let a = ResolvedWindow(windowStart: "2029-05-13", windowEnd: "2029-05-13", precision: .day, dueAt: nil)
        let b = ResolvedWindow(windowStart: "2029-05-13", windowEnd: "2029-05-13", precision: .day, dueAt: nil)
        #expect(a == b)
    }
}
