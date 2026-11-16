import Foundation
import Testing
@testable import Parentodo

/// Civil-date oracle independent of production formatting: civil dates are
/// computed on a DST-free UTC timeline.
enum CivilDateOracle {
    static func zone(_ identifier: String) -> TimeZone {
        guard let zone = TimeZone(identifier: identifier) else {
            preconditionFailure("unknown zone \(identifier)")
        }
        return zone
    }

    static func gregorian(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    static func civilDate(of instant: Date, in zone: TimeZone) -> String {
        format(gregorian(in: zone).dateComponents([.year, .month, .day], from: instant))
    }

    static func civilAdd(_ iso: String, _ component: Calendar.Component, _ value: Int) -> String {
        let utc = gregorian(in: zone("UTC"))
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        let noon = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? Date()
        let moved = utc.date(byAdding: component, value: value, to: noon) ?? noon
        return format(utc.dateComponents([.year, .month, .day], from: moved))
    }

    private static func format(_ c: DateComponents) -> String {
        String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// Each zone loses an hour at a day boundary: Nuuk at the end of a day, Santiago and Cairo at its start.
@Suite("Civil day arithmetic across DST transitions")
struct CivilDayArithmeticDSTTests {
    static let gapZones = ["America/Nuuk", "America/Santiago", "Africa/Cairo"]

    private static func instantsBeforeTransitions(in zone: TimeZone) -> [Date] {
        var instants: [Date] = []
        var cursor = ISO8601DateFormatter().date(from: "2024-01-01T00:00:00Z") ?? Date()
        let end = ISO8601DateFormatter().date(from: "2028-01-01T00:00:00Z") ?? Date()
        while let transition = zone.nextDaylightSavingTimeTransition(after: cursor), transition < end {
            for step in -(2 * 48)..<(2 * 48) {
                instants.append(transition.addingTimeInterval(Double(step) * 1_800))
            }
            cursor = transition
        }
        return instants
    }

    @Test("a Guide distance of N days moves the anchor's civil date by N days", arguments: gapZones)
    func guideDayDistanceMovesCivilDate(zoneID: String) {
        let zone = CivilDateOracle.zone(zoneID)
        let anchors = Self.instantsBeforeTransitions(in: zone)
        #expect(anchors.count >= 4 * 2 * 96, "\(zoneID) has DST transitions to cross")
        for anchor in anchors {
            for days in [1, 7, 30] {
                let window = ScheduleResolver.resolve(
                    anchor: anchor,
                    rule: ScheduleRule(distance: DateComponents(day: days)),
                    timeZone: zone
                )
                let local = CivilDateOracle.civilDate(of: anchor, in: zone)
                let expected = CivilDateOracle.civilAdd(local, .day, days)
                if window.windowStart != expected {
                    Issue.record("\(zoneID) +\(days)d from \(anchor) (\(local)) gave \(window.windowStart), want \(expected)")
                    return
                }
            }
        }
    }

    @Test("the Tomorrow chip is the next civil day", arguments: gapZones)
    func tomorrowIsNextCivilDay(zoneID: String) {
        let zone = CivilDateOracle.zone(zoneID)
        let todays = Self.instantsBeforeTransitions(in: zone)
        #expect(todays.count >= 4 * 2 * 96, "\(zoneID) has DST transitions to cross")
        for today in todays {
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
}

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
