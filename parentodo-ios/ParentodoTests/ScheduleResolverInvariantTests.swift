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
