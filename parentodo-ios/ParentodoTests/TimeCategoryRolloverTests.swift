import Foundation
import Testing
@testable import Parentodo

/// Buckets must come from the device's current civil calendar. A calendar captured
/// when `todos` last changed keeps yesterday's buckets after a flight, and a stale
/// day key can duplicate or drop rows across a DST transition.
@Suite("TimeCategory rollover")
struct TimeCategoryRolloverTests {

    @Test("a time zone change recomputes buckets")
    @MainActor func timeZoneChangeRecomputesBuckets() {
        var currentCalendar = Self.calendar("Asia/Seoul")
        let now = Self.date("2026-03-10T08:00:00+09:00")
        let store = FamilyDataStore(clock: { now }, calendar: { currentCalendar })
        store.todos = [Self.makeTodo(id: "window", windowStart: "2026-03-10")]

        #expect(store.todosFor(.today).map(\.id) == ["window"])

        // Same instant seen in San Francisco: 2026-03-09 16:00 PDT.
        currentCalendar = Self.calendar("America/Los_Angeles")
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)

        #expect(store.todosFor(.tomorrow).map(\.id) == ["window"])
        #expect(store.todosFor(.today).isEmpty)
    }

    @Test("a DST week keeps every row in exactly one bucket")
    @MainActor func dstWeekKeepsEachRowOnce() {
        let cases: [(today: String, week: [String])] = [
            // 23-hour day.
            ("2026-03-08", ["2026-03-07", "2026-03-08", "2026-03-09", "2026-03-10", "2026-03-11"]),
            // 25-hour day.
            ("2026-11-01", ["2026-10-31", "2026-11-01", "2026-11-02", "2026-11-03", "2026-11-04"])
        ]

        for testCase in cases {
            let cal = Self.calendar("America/Los_Angeles")
            let now = Self.noon(testCase.today, in: cal)
            let store = FamilyDataStore(clock: { now }, calendar: { cal })
            store.todos = testCase.week.map { Self.makeTodo(id: $0, windowStart: $0) }

            let bucketed = store.groupedTodos.values.flatMap { $0 }.map(\.id)
            #expect(bucketed.count == testCase.week.count)
            #expect(Set(bucketed) == Set(testCase.week))

            #expect(store.todosFor(.reschedule).map(\.id) == [testCase.week[0]])
            #expect(store.todosFor(.today).map(\.id) == [testCase.today])
            #expect(store.todosFor(.tomorrow).map(\.id) == [testCase.week[2]])
        }
    }

    @Test("a non-Gregorian device calendar still parses civil dates as Gregorian")
    @MainActor func nonGregorianDeviceCalendarParsesGregorian() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let now = Self.noon("2026-03-10", in: Self.calendar("America/Los_Angeles"))
        let store = FamilyDataStore(clock: { now }, calendar: { buddhist })
        store.todos = [Self.makeTodo(id: "window", windowStart: "2026-03-10")]

        #expect(store.todosFor(.today).map(\.id) == ["window"])
    }

    @Test("a new day recomputes buckets")
    @MainActor func dayChangeRecomputesBuckets() {
        let cal = Self.calendar("Asia/Seoul")
        var now = Self.noon("2026-03-10", in: cal)
        let store = FamilyDataStore(clock: { now }, calendar: { cal })
        store.todos = [Self.makeTodo(id: "window", windowStart: "2026-03-10")]
        #expect(store.todosFor(.today).map(\.id) == ["window"])

        now = Self.noon("2026-03-11", in: cal)
        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)

        #expect(store.todosFor(.reschedule).map(\.id) == ["window"])
    }

    // MARK: - Fixtures

    private static func calendar(_ timeZone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        return calendar
    }

    private static func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso) ?? .distantPast
    }

    private static func noon(_ isoDay: String, in calendar: Calendar) -> Date {
        let parts = isoDay.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .distantPast
    }

    private static func makeTodo(id: String, windowStart: String) -> Todo {
        Todo(
            id: id, title: "Test \(id)", sortOrder: 1,
            windowStart: windowStart, windowEnd: windowStart,
            precision: .day, dueAt: nil, memo: nil,
            status: .pending, completedAt: nil,
            taskType: nil, createdAt: nil
        )
    }
}
