import Foundation
import Testing
@testable import Parentodo

/// The zone used for day arithmetic must also be the zone the result is formatted in.
/// Kiritimati (+14) and Pago_Pago (-11) are 25 h apart, so at least one is more than
/// 12 h from whatever zone the runner uses.
@Suite("Civil day arithmetic formats in the zone it computes in")
struct CivilDayZoneConsistencyTests {
    static let farZones = ["Pacific/Kiritimati", "Pacific/Pago_Pago", "Asia/Seoul", "America/Los_Angeles"]

    private static var halfHoursOfAWeek: [Date] {
        let start = ISO8601DateFormatter().date(from: "2024-01-29T00:00:00Z") ?? Date()
        return (0..<(7 * 48)).map { start.addingTimeInterval(Double($0) * 1_800) }
    }

    @Test("a Guide distance resolves to the civil answer in the requested zone", arguments: farZones)
    func guideDistanceUsesRequestedZone(zoneID: String) {
        let zone = CivilDateOracle.zone(zoneID)
        let cases: [(DateComponents, Calendar.Component, Int)] = [
            (DateComponents(day: 1), .day, 1),
            (DateComponents(month: 1), .month, 1)
        ]
        for anchor in Self.halfHoursOfAWeek {
            for (distance, component, value) in cases {
                let window = ScheduleResolver.resolve(
                    anchor: anchor,
                    rule: ScheduleRule(distance: distance),
                    timeZone: zone
                )
                let local = CivilDateOracle.civilDate(of: anchor, in: zone)
                let expected = CivilDateOracle.civilAdd(local, component, value)
                if window.windowStart != expected || window.windowEnd != expected {
                    Issue.record("\(zoneID) \(distance) from \(anchor) (\(local)) gave \(window.windowStart)...\(window.windowEnd), want \(expected)")
                    return
                }
            }
        }
    }

    @Test("Tomorrow resolves to the next civil day in the calendar's zone", arguments: farZones)
    func tomorrowUsesCalendarZone(zoneID: String) {
        let zone = CivilDateOracle.zone(zoneID)
        for today in Self.halfHoursOfAWeek {
            let window = DateSelection.resolve(
                chip: .tomorrow,
                calendar: CivilDateOracle.gregorian(in: zone),
                today: today
            )
            let local = CivilDateOracle.civilDate(of: today, in: zone)
            let expected = CivilDateOracle.civilAdd(local, .day, 1)
            if window.windowStart != expected {
                Issue.record("\(zoneID) tomorrow from \(today) (\(local)) gave \(window.windowStart), want \(expected)")
                return
            }
        }
    }

    @Test("Today resolves to the civil day in the calendar's zone", arguments: farZones)
    func todayUsesCalendarZone(zoneID: String) {
        let zone = CivilDateOracle.zone(zoneID)
        for today in Self.halfHoursOfAWeek {
            let window = DateSelection.resolve(
                chip: .today,
                calendar: CivilDateOracle.gregorian(in: zone),
                today: today
            )
            let expected = CivilDateOracle.civilDate(of: today, in: zone)
            if window.windowStart != expected {
                Issue.record("\(zoneID) today from \(today) gave \(window.windowStart), want \(expected)")
                return
            }
        }
    }
}
