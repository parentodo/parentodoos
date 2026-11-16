import Foundation
import Testing
@testable import Parentodo

/// Day arithmetic must move the civil date by exactly N days in the device time zone, whatever the
/// wall-clock time of the starting instant. Sweeps the DST transitions of the zone the tests run in;
/// run with TZ=America/Godthab to cover a gap that removes the last hour of a day.
@Suite("Civil day arithmetic across DST transitions")
struct CivilDayArithmeticDSTTests {
    private static func civilAdd(_ iso: String, days: Int) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .current
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        let date = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? Date()
        let moved = utc.date(byAdding: .day, value: days, to: date) ?? date
        let c = utc.dateComponents([.year, .month, .day], from: moved)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static var instantsBeforeTransitions: [Date] {
        let zone = TimeZone.current
        var instants: [Date] = []
        var cursor = Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01T00:00:00Z
        let end = Date(timeIntervalSince1970: 1_830_297_600) // 2028-01-01T00:00:00Z
        while let transition = zone.nextDaylightSavingTimeTransition(after: cursor), transition < end {
            for step in 0..<(8 * 48) {
                instants.append(transition.addingTimeInterval(-Double(step) * 1_800))
            }
            cursor = transition
        }
        return instants
    }

    @Test("a Guide distance of N days moves the anchor's civil date by N days")
    func guideDayDistanceMovesCivilDate() {
        for anchor in Self.instantsBeforeTransitions {
            for days in [1, 7, 30] {
                let window = ScheduleResolver.resolve(anchor: anchor, rule: ScheduleRule(distance: DateComponents(day: days)))
                let expected = Self.civilAdd(anchor.isoDateString, days: days)
                if window.windowStart != expected {
                    Issue.record("+\(days)d from \(anchor) (\(anchor.isoDateString)) gave \(window.windowStart), want \(expected)")
                    return
                }
            }
        }
    }

    @Test("the Tomorrow chip is the next civil day")
    func tomorrowIsNextCivilDay() {
        for today in Self.instantsBeforeTransitions {
            let window = DateSelection.resolve(chip: .tomorrow, today: today)
            let expected = Self.civilAdd(today.isoDateString, days: 1)
            if window.windowStart != expected {
                Issue.record("tomorrow from \(today) (\(today.isoDateString)) gave \(window.windowStart), want \(expected)")
                return
            }
        }
    }
}
