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
}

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
}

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
}

@Suite("ScheduleResolver Invariants")
struct ScheduleResolverInvariantTests {

    private static let sampleAnchors: [(label: String, date: Date)] = [
        ("2020-01-01", makeDate(year: 2020, month: 1, day: 1)),
        ("2015-07-15", makeDate(year: 2015, month: 7, day: 15)),
        ("2018-09-01", makeDate(year: 2018, month: 9, day: 1))
    ]

    @Test("all guides: windowEnd >= windowStart")
    func windowValidity() {
        for guide in GuideLoader.loadAllUnfiltered() {
            for anchor in Self.sampleAnchors {
                for item in guide.items {
                    let w = ScheduleResolver.resolve(
                        anchor: anchor.date, rule: item.scheduleRule
                    )
                    #expect(
                        w.windowEnd >= w.windowStart,
                        "[\(guide.id)] item \(item.id) anchor=\(anchor.label): end < start"
                    )
                }
            }
        }
    }

    @Test("all guides: items with same distance resolve to a contiguous period")
    func targetCoherence() {
        for guide in GuideLoader.loadAllUnfiltered() {
            for anchor in Self.sampleAnchors {
                // Group items by their distance
                var groups: [String: [String]] = [:]
                for item in guide.items {
                    let key = item.scheduleRule.distance.description
                    let w = ScheduleResolver.resolve(
                        anchor: anchor.date, rule: item.scheduleRule
                    )
                    groups[key, default: []].append(w.windowStart)
                }

                for (distance, starts) in groups {
                    let sorted = starts.sorted()
                    guard let first = sorted.first, let last = sorted.last,
                          let firstDate = Date.fromISODateString(first),
                          let lastDate = Date.fromISODateString(last) else { continue }

                    let gap = Calendar.current.dateComponents([.month], from: firstDate, to: lastDate)
                    #expect(
                        (gap.month ?? 0) <= 11,
                        Comment("[\(guide.id)] distance=\(distance) anchor=\(anchor.label): span \(first)~\(last) exceeds 11 months")
                    )
                }
            }
        }
    }

    @Test("larger distance produces later dates")
    func distanceProportionality() {
        let anchor = makeDate(year: 2020, month: 1, day: 1)
        let distances = [5, 6, 7, 8, 9, 10]
        var previous: String?

        for dist in distances {
            let rule = ScheduleRule(distance: DateComponents(year: dist))
            let w = ScheduleResolver.resolve(anchor: anchor, rule: rule)
            if let prev = previous {
                #expect(
                    w.windowStart > prev,
                    "distance year:\(dist) should be after year:\(dist-1)"
                )
            }
            previous = w.windowStart
        }
    }

    // MARK: - Month Portion Tests

    @Test("Month portion early: resolves to 1st–10th")
    func monthPortionEarly() {
        let anchor = makeDate(year: 2018, month: 9, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 8, month: 1),
            windowDuration: .portion(.early)
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.windowStart == "2026-10-01")
        #expect(result.windowEnd == "2026-10-10")
        #expect(result.precision == .monthPortion)
    }

    @Test("Month portion mid: resolves to 11th–20th")
    func monthPortionMid() {
        let anchor = makeDate(year: 2018, month: 9, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 8, month: 1),
            windowDuration: .portion(.mid)
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.windowStart == "2026-10-11")
        #expect(result.windowEnd == "2026-10-20")
        #expect(result.precision == .monthPortion)
    }

    @Test("Month portion late: resolves to 21st–last day of month")
    func monthPortionLate() {
        let anchor = makeDate(year: 2018, month: 9, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 8, month: 1),
            windowDuration: .portion(.late)
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.windowStart == "2026-10-21")
        #expect(result.windowEnd == "2026-10-31")
        #expect(result.precision == .monthPortion)
    }

    @Test("Month portion late in February (non-leap): ends on 28th")
    func monthPortionLateFebruary() {
        let anchor = makeDate(year: 2018, month: 9, day: 1)
        // distance year:8, month:5 → Feb 2027 (non-leap)
        let rule = ScheduleRule(
            distance: DateComponents(year: 8, month: 5),
            windowDuration: .portion(.late)
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.windowEnd == "2027-02-28")
    }

    @Test("Month portion late in February (leap year): ends on 29th")
    func monthPortionLateFebruaryLeap() {
        let anchor = makeDate(year: 2020, month: 9, day: 1)
        // distance year:8, month:5 → Feb 2029. But 2029 is not a leap year.
        // Use anchor 2016-09-01 + 8y5m → Feb 2025. 2025 is not leap either.
        // Use anchor 2019-09-01 + 8y5m → Feb 2028. 2028 IS a leap year.
        let leapAnchor = makeDate(year: 2019, month: 9, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 8, month: 5),
            windowDuration: .portion(.late)
        )
        let result = ScheduleResolver.resolve(anchor: leapAnchor, rule: rule)

        #expect(result.windowEnd == "2028-02-29")
    }

    @Test("Month portion with delta days shifts both start and end")
    func monthPortionWithDelta() {
        let anchor = makeDate(year: 2018, month: 9, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 8, month: 1),
            windowDuration: .portion(.early)
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: 3)

        #expect(result.windowStart == "2026-10-04")
        #expect(result.windowEnd == "2026-10-13")
    }

    @Test("resolve is deterministic across multiple calls")
    func determinism() {
        let anchor = makeDate(year: 2020, month: 6, day: 15)
        let rule = ScheduleRule(
            distance: DateComponents(year: 3),
            target: DateComponents(month: 9, day: 1),
            windowDuration: .components(DateComponents(day: 7))
        )

        let results = (0..<10).map { _ in
            ScheduleResolver.resolve(anchor: anchor, rule: rule)
        }

        for r in results {
            #expect(r == results[0], "resolve must be deterministic")
        }
    }
}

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
}
