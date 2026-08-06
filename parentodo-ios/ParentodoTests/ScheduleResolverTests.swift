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

@Suite("ScheduleResolver.resolve")
struct ScheduleResolverResolveTests {

    // MARK: - Offset Only (no target, no window)

    @Test("Offset only: week:-9 from due date gives exact day 9 weeks before")
    func offsetOnlyWeeksBefore() {
        let dueDate = makeDate(year: 2029, month: 7, day: 15)
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: -9))
        let result = ScheduleResolver.resolve(anchor: dueDate, rule: rule)

        #expect(result.windowStart == result.windowEnd) // exact day
        #expect(result.precision == .day)
        #expect(result.dueAt != nil)
    }

    @Test("Offset only: week:+3 from due date gives date 3 weeks after")
    func offsetOnlyWeeksAfter() {
        let dueDate = makeDate(year: 2029, month: 7, day: 15)
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: 3))
        let result = ScheduleResolver.resolve(anchor: dueDate, rule: rule)

        #expect(result.windowStart == "2029-08-05")
        #expect(result.precision == .day)
    }

    @Test("Offset only: year:3 from birth date")
    func offsetYears() {
        let birthDate = makeDate(year: 2024, month: 3, day: 15)
        let rule = ScheduleRule(distance: DateComponents(year: 3))
        let result = ScheduleResolver.resolve(anchor: birthDate, rule: rule)

        #expect(result.windowStart == "2027-03-15")
        #expect(result.precision == .day)
    }

    // MARK: - Offset + Target (aligned to calendar position)

    @Test("Offset + target: 七五三 at age 3 → November 15")
    func targetAlignment() {
        let birthDate = makeDate(year: 2024, month: 6, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 3),
            target: DateComponents(month: 11, day: 15)
        )
        let result = ScheduleResolver.resolve(anchor: birthDate, rule: rule)

        #expect(result.windowStart == "2027-11-15")
        #expect(result.windowEnd == "2027-11-15")
        #expect(result.precision == .day)
    }

    @Test("Year boundary: base in April, target month:2 → next February")
    func yearBoundaryCrossing() {
        // school entry = March 1, 2030. distance year:2 → 2032-03-01
        // target month:2, day:11 → since Feb < March, nextDate goes to 2033-02-11
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 2, day: 11),
            windowDuration: .components(DateComponents(day: 10))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // base = 2032-03-01, target month:2 is before March → next occurrence is 2033-02-11
        #expect(result.windowStart == "2033-02-11")
        #expect(result.precision == .period)
    }

    @Test("Target with weekOfMonth: 봄 소풍 5월 2주차")
    func targetWithWeekOfMonth() {
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 5, weekOfMonth: 2),
            windowDuration: .components(DateComponents(day: 7))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // Should land in May 2032, week 2
        #expect(result.windowStart.hasPrefix("2032-05"))
        #expect(result.precision == .week)
    }

    // MARK: - Window Duration (fuzzy dates)

    @Test("Window duration: 10-day period")
    func windowPeriod() {
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 3, day: 1),
            windowDuration: .components(DateComponents(day: 10))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.precision == .period)
        #expect(result.dueAt == nil) // fuzzy → no dueAt
        #expect(result.windowStart != result.windowEnd)
    }

    @Test("Window duration: 1 month → month precision")
    func windowMonth() {
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 10),
            windowDuration: .components(DateComponents(month: 1))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.precision == .month)
        #expect(result.dueAt == nil)
    }

    @Test("Window duration: 7 days → week precision")
    func windowWeek() {
        let anchor = makeDate(year: 2030, month: 3, day: 1)
        let rule = ScheduleRule(
            distance: DateComponents(year: 2),
            target: DateComponents(month: 5, weekOfMonth: 2),
            windowDuration: .components(DateComponents(day: 7))
        )
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        #expect(result.precision == .week)
    }

    // MARK: - User Delta Days

    @Test("Delta days shifts both start and end")
    func deltaDaysShift() {
        let anchor = makeDate(year: 2029, month: 7, day: 15)
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: -9))

        let original = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: 0)
        let shifted = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: 3)

        let originalDate = Date.fromISODateString(original.windowStart)!
        let shiftedDate = Date.fromISODateString(shifted.windowStart)!
        let cal = Calendar(identifier: .gregorian)
        let diff = cal.dateComponents([.day], from: originalDate, to: shiftedDate).day!

        #expect(diff == 3)
    }

    @Test("Negative delta days shifts backward")
    func negativeDeltaDays() {
        let anchor = makeDate(year: 2029, month: 7, day: 15)
        let rule = ScheduleRule(distance: DateComponents(weekOfYear: -9))

        let original = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: 0)
        let shifted = ScheduleResolver.resolve(anchor: anchor, rule: rule, deltaDays: -5)

        let originalDate = Date.fromISODateString(original.windowStart)!
        let shiftedDate = Date.fromISODateString(shifted.windowStart)!
        let cal = Calendar(identifier: .gregorian)
        let diff = cal.dateComponents([.day], from: originalDate, to: shiftedDate).day!

        #expect(diff == -5)
    }

    // MARK: - Edge Cases

    @Test("Leap year: Feb 29 anchor")
    func leapYearAnchor() {
        let anchor = makeDate(year: 2028, month: 2, day: 29) // 2028 is a leap year
        let rule = ScheduleRule(distance: DateComponents(year: 1))
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // Feb 29 + 1 year → Feb 28 2029 (non-leap year)
        #expect(result.windowStart == "2029-02-28" || result.windowStart == "2029-03-01")
    }

    @Test("Short month boundary: Jan 31 + 1 month")
    func shortMonthBoundary() {
        let anchor = makeDate(year: 2029, month: 1, day: 31)
        let rule = ScheduleRule(distance: DateComponents(month: 1))
        let result = ScheduleResolver.resolve(anchor: anchor, rule: rule)

        // Jan 31 + 1 month → Feb 28 (clamped)
        #expect(result.windowStart == "2029-02-28")
    }

    @Test("Exact day has dueAt, fuzzy does not")
    func dueAtPresence() {
        let anchor = makeDate(year: 2029, month: 7, day: 15)

        let exact = ScheduleResolver.resolve(
            anchor: anchor,
            rule: ScheduleRule(distance: DateComponents(weekOfYear: -9))
        )
        #expect(exact.dueAt != nil)

        let fuzzy = ScheduleResolver.resolve(
            anchor: anchor,
            rule: ScheduleRule(
                distance: DateComponents(year: 2),
                target: DateComponents(month: 10),
                windowDuration: .components(DateComponents(month: 1))
            )
        )
        #expect(fuzzy.dueAt == nil)
    }
}

// MARK: - Distance with Month Precision Tests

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
