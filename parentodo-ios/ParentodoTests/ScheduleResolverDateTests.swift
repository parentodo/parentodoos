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


@Suite("ScheduleResolver.resolveAnchorDate")
struct AnchorResolutionTests {

    @Test("birthDate anchor returns the birth date directly")
    func birthDateAnchor() {
        let birth = makeDate(year: 2024, month: 6, day: 15)
        let result = ScheduleResolver.resolveAnchorDate(
            anchorType: .birthDate, birthDate: birth, isBorn: true
        )
        #expect(result == birth)
    }

    @Test("dueDate anchor returns birthDate (stores due date for pregnant)")
    func dueDateAnchor() {
        let dueDate = makeDate(year: 2029, month: 7, day: 15)
        let result = ScheduleResolver.resolveAnchorDate(
            anchorType: .dueDate, birthDate: dueDate, isBorn: false
        )
        #expect(result == dueDate)
    }

    @Test("schoolEntryDate auto-calculates: birth 2020 → entry 2027-03-01")
    func schoolEntryAutoCalc() {
        let birth = makeDate(year: 2020, month: 8, day: 10)
        let result = ScheduleResolver.resolveAnchorDate(
            anchorType: .schoolEntryDate, birthDate: birth, isBorn: true
        )
        #expect(result.isoDateString == "2027-03-01")
    }

    @Test("schoolEntryDate with override uses specified year")
    func schoolEntryOverride() {
        let birth = makeDate(year: 2020, month: 8, day: 10)
        let result = ScheduleResolver.resolveAnchorDate(
            anchorType: .schoolEntryDate, birthDate: birth, isBorn: true,
            schoolEntryYearOverride: 2028
        )
        #expect(result.isoDateString == "2028-03-01")
    }
}

// MARK: - Korean School Entry Tests

@Suite("ScheduleResolver.resolveSchoolEntryDate")
struct SchoolEntryTests {

    @Test("Born 2020 → entry 2027")
    func born2020() {
        let birth = makeDate(year: 2020, month: 3, day: 15)
        let entry = ScheduleResolver.resolveSchoolEntryDate(birthDate: birth)
        #expect(entry.isoDateString == "2027-03-01")
    }

    @Test("Born December 2019 → entry 2026")
    func bornDecember() {
        let birth = makeDate(year: 2019, month: 12, day: 31)
        let entry = ScheduleResolver.resolveSchoolEntryDate(birthDate: birth)
        #expect(entry.isoDateString == "2026-03-01")
    }
}

// MARK: - Precision Derivation Tests

@Suite("Date.isoDateString")
struct DateISOStringTests {

    @Test("Formats date as YYYY-MM-DD with zero padding")
    func formatZeroPadded() {
        let date = makeDate(year: 2029, month: 3, day: 5)
        #expect(date.isoDateString == "2029-03-05")
    }

    @Test("Round-trip: format then parse")
    func roundTrip() {
        let original = makeDate(year: 2029, month: 11, day: 15)
        let str = original.isoDateString
        let parsed = Date.fromISODateString(str)
        #expect(parsed != nil)
        #expect(parsed!.isoDateString == "2029-11-15")
    }

    @Test("Parse invalid string returns nil")
    func parseInvalid() {
        #expect(Date.fromISODateString("not-a-date") == nil)
        #expect(Date.fromISODateString("2029/03/05") == nil)
    }
}

// MARK: - Resolver Invariants (all guides)

@Suite("ScheduleResolver.resolveWindow")
struct ScheduleResolverWindowTests {
    @Test("missing schedule source returns cached window with diagnostic")
    func missingScheduleSourceUsesCachedWindow() {
        let todo = makeWindowTodo(scheduleRule: nil)

        let resolution = ScheduleResolver.resolveWindow(todo: todo, anchor: makeDate(year: 2026, month: 5, day: 1))

        #expect(resolution.window.windowStart == "2026-06-01")
        #expect(resolution.window.windowEnd == "2026-06-07")
        #expect(resolution.diagnostic == .missingScheduleSource)
    }

    @Test("missing anchor returns cached window with diagnostic")
    func missingAnchorUsesCachedWindow() {
        let todo = makeWindowTodo(scheduleRule: ScheduleRule(distance: DateComponents(day: 10)))

        let resolution = ScheduleResolver.resolveWindow(todo: todo, anchor: nil)

        #expect(resolution.window.windowStart == "2026-06-01")
        #expect(resolution.diagnostic == .missingAnchor)
    }

    @Test("malformed cached window returns safe fallback")
    func malformedCachedWindowUsesSafeFallback() {
        let todo = makeWindowTodo(scheduleRule: nil, windowStart: "invalid", windowEnd: "2026-06-07")

        let resolution = ScheduleResolver.resolveWindow(todo: todo, anchor: nil)

        #expect(resolution.window.windowStart == "1970-01-01")
        #expect(resolution.window.windowEnd == "1970-01-01")
        #expect(resolution.diagnostic == .malformedCachedWindow)
    }

    @Test("occurrence date does not affect resolved schedule window")
    func occurrenceDateDoesNotAffectResolvedWindow() {
        let anchor = makeDate(year: 2026, month: 5, day: 1)
        let rule = ScheduleRule(distance: DateComponents(day: 10))
        let noOccurrence = makeWindowTodo(scheduleRule: rule, occurredOn: nil)
        let pastOccurrence = makeWindowTodo(scheduleRule: rule, occurredOn: "2020-01-01")
        let futureOccurrence = makeWindowTodo(scheduleRule: rule, occurredOn: "2030-01-01")

        let expected = ScheduleResolver.resolveWindow(todo: noOccurrence, anchor: anchor)
        #expect(ScheduleResolver.resolveWindow(todo: pastOccurrence, anchor: anchor) == expected)
        #expect(ScheduleResolver.resolveWindow(todo: futureOccurrence, anchor: anchor) == expected)
    }

    private func makeWindowTodo(
        scheduleRule: ScheduleRule?,
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07",
        occurredOn: String? = nil
    ) -> Todo {
        Todo(
            id: "window-todo",
            guideId: "guide-1",
            subscriptionId: "subscription-1",
            title: "Todo",
            scheduleRule: scheduleRule,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .done,
            completedAt: nil,
            occurredOn: occurredOn,
            taskType: nil,
            createdAt: nil
        )
    }
}
