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
