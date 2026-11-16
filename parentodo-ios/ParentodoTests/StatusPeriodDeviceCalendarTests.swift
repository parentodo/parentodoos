import Foundation
import Testing
@testable import Parentodo

@MainActor
@Suite("StatusPeriod filter on non-Gregorian device calendars")
struct StatusPeriodDeviceCalendarTests {

    private func makeTodo(id: String, windowStart: String) -> Todo {
        Todo(
            id: id,
            guideId: nil,
            title: "T",
            scheduleRule: nil,
            sortOrder: 0,
            windowStart: windowStart,
            windowEnd: windowStart,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    @Test(arguments: [
        (Calendar.Identifier.gregorian, "en_US"),
        (.buddhist, "th_TH@calendar=buddhist"),
        (.japanese, "ja_JP@calendar=japanese"),
        (.islamicUmmAlQura, "ar_SA@calendar=islamic-umalqura"),
        (.hebrew, "he_IL@calendar=hebrew")
    ])
    func periodsMatchStoredGregorianDates(identifier: Calendar.Identifier, locale: String) throws {
        var device = Calendar(identifier: identifier)
        device.locale = Locale(identifier: locale)
        device.timeZone = .current
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        let now = try #require(gregorian.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 12)))

        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        store.todos = [
            makeTodo(id: "this-week", windowStart: "2026-11-13"),
            makeTodo(id: "this-year", windowStart: "2026-02-10"),
            makeTodo(id: "last-year", windowStart: "2025-11-14")
        ]

        func ids(_ period: StatusPeriod) -> [String] {
            store.filteredTodos(for: period, calendar: device, now: now).map(\.id)
        }
        #expect(ids(.thisYear) == ["this-week", "this-year"])
        #expect(ids(.thisMonth) == ["this-week"])
        #expect(ids(.thisWeek) == ["this-week"])
        #expect(ids(.all).count == 3)
    }
}
