import Foundation
import Testing
@testable import Parentodo

// This Week is the calendar week that contains today, starting on the device calendar's first
// weekday, as This Month and This Year are the calendar month and year.

@MainActor
@Suite("Status This Week is the calendar week")
struct StatusWeekBoundaryTests {
    private static let sunday = 1
    private static let monday = 2

    private static func calendar(firstWeekday: Int, timeZone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private static func instant(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, in calendar: Calendar
    ) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private static func todo(on date: String) -> Todo {
        Todo(
            id: date, guideId: nil, title: "T", scheduleRule: nil, sortOrder: 0,
            windowStart: date, windowEnd: date, precision: .day, dueAt: nil, memo: nil,
            status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
    }

    private static func store(_ dates: [String]) -> FamilyDataStore {
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(), familyRepo: MockFamilyRepository(), userRepo: MockUserRepository()
        )
        store.todos = dates.map(todo(on:))
        return store
    }

    /// The dates of `candidates` that This Week keeps at `now`.
    private func week(_ candidates: [String], calendar: Calendar, now: Date) -> [String] {
        Self.store(candidates).filteredTodos(for: .thisWeek, calendar: calendar, now: now).map(\.windowStart).sorted()
    }

    @Test("A Sunday-first week runs Sunday through Saturday, later days included")
    func sundayFirst() {
        let calendar = Self.calendar(firstWeekday: Self.sunday)
        let wednesday = Self.instant(2026, 11, 18, in: calendar)
        let kept = week(
            ["2026-11-14", "2026-11-15", "2026-11-18", "2026-11-21", "2026-11-22"], calendar: calendar, now: wednesday
        )
        #expect(kept == ["2026-11-15", "2026-11-18", "2026-11-21"])
    }

    @Test("A Monday-first week runs Monday through Sunday")
    func mondayFirst() {
        let calendar = Self.calendar(firstWeekday: Self.monday)
        let wednesday = Self.instant(2026, 11, 18, in: calendar)
        let kept = week(["2026-11-15", "2026-11-16", "2026-11-22", "2026-11-23"], calendar: calendar, now: wednesday)
        #expect(kept == ["2026-11-16", "2026-11-22"])
    }

    @Test("On the first weekday the week starts today, not six days back")
    func firstWeekdayStartsFresh() {
        let calendar = Self.calendar(firstWeekday: Self.monday)
        let mondayMidnight = Self.instant(2026, 11, 16, 0, 0, in: calendar)
        let kept = week(
            ["2026-11-10", "2026-11-15", "2026-11-16", "2026-11-22"], calendar: calendar, now: mondayMidnight
        )
        #expect(kept == ["2026-11-16", "2026-11-22"])
    }

    @Test("A week that crosses a month keeps both months' days")
    func monthCrossing() {
        let calendar = Self.calendar(firstWeekday: Self.monday)
        let tuesday = Self.instant(2026, 12, 1, in: calendar)
        let kept = week(
            ["2026-11-29", "2026-11-30", "2026-12-01", "2026-12-06", "2026-12-07"], calendar: calendar, now: tuesday
        )
        #expect(kept == ["2026-11-30", "2026-12-01", "2026-12-06"])
    }

    @Test("A week that crosses New Year keeps last year's days, which This Year drops")
    func yearCrossing() {
        let calendar = Self.calendar(firstWeekday: Self.sunday)
        let newYearsDay = Self.instant(2027, 1, 1, in: calendar)
        let candidates = ["2026-12-26", "2026-12-27", "2026-12-31", "2027-01-01", "2027-01-02", "2027-01-03"]
        let kept = week(candidates, calendar: calendar, now: newYearsDay)
        #expect(kept == ["2026-12-27", "2026-12-31", "2027-01-01", "2027-01-02"])

        let thisYear = Self.store(candidates)
            .filteredTodos(for: .thisYear, calendar: calendar, now: newYearsDay)
            .map(\.windowStart)
        #expect(!Set(kept).isSubset(of: Set(thisYear)), "This Week is not a subset of This Year in a New Year week")
    }

    @Test("The week that starts daylight saving time keeps all seven days")
    func springForward() {
        let calendar = Self.calendar(firstWeekday: Self.sunday, timeZone: "America/New_York")
        let saturdayLate = Self.instant(2026, 3, 14, 23, 30, in: calendar)
        let justAfterTheJump = Self.instant(2026, 3, 8, 3, 30, in: calendar)
        for now in [saturdayLate, justAfterTheJump] {
            let kept = week(["2026-03-07", "2026-03-08", "2026-03-14", "2026-03-15"], calendar: calendar, now: now)
            #expect(kept == ["2026-03-08", "2026-03-14"], "at \(now)")
        }
    }

    @Test("The week that ends daylight saving time keeps all seven days")
    func fallBack() {
        let calendar = Self.calendar(firstWeekday: Self.sunday, timeZone: "America/New_York")
        let saturdayLate = Self.instant(2026, 11, 7, 23, 59, in: calendar)
        let kept = week(["2026-10-31", "2026-11-01", "2026-11-07", "2026-11-08"], calendar: calendar, now: saturdayLate)
        #expect(kept == ["2026-11-01", "2026-11-07"])
    }
}
