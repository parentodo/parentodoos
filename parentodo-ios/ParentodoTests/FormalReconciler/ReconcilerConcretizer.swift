import Foundation
@testable import Parentodo

/// The value of one abstract Todo in RescheduleCoordinator.tla: in today's briefing, promoted to its
/// own reminder, or closed.
enum AbstractValue: String, CaseIterable, Sendable {
    case brief, promo, off
}

/// One request of the model's OS queue: identifier, the Todos a briefing lists, day and session.
struct AbstractRequest: Hashable, Sendable, CustomStringConvertible {
    let id: String
    let body: [String]
    let day: Int
    let session: Int

    var description: String { "\(id)[\(body.joined(separator: ","))]d\(day)s\(session)" }
}

/// Seam S5: maps the model's worlds onto real Todos and the OS queue back onto the model's requests.
/// Day 0 is Monday 2031-01-06 at 07:00 device time, before the 08:00 briefing and the 09:00 promoted
/// fire, so every request of a day triggers on that day. Dates are literal civil dates and the zone is the
/// device's; no process-wide time zone is changed (other suites run beside this one).
enum ReconcilerConcretizer {
    static let todoIds = ["t1", "t2"]
    static let briefingIdentifier = "briefing_today_repeating"

    static func now(day: Int) -> Date {
        coverageDate(2031, 1, 6 + day, hour: 7)
    }

    static func clock(day: @escaping @Sendable () -> Int) -> AppClock {
        AppClock(now: { now(day: day()) }, calendar: { Calendar(identifier: .gregorian) })
    }

    static func session(_ generation: Int) -> NotificationSession {
        NotificationSession(userId: "user-1", familyId: "family-\(generation)", generation: generation)
    }

    /// brief: a Guide Todo in today's briefing (window 2031-01-06...09, at most 7 days, so always exposed).
    /// promo: a Guide Todo whose fuzzy window ends within 7 days, so PromotionEngine promotes it.
    /// off: the briefing Todo, done.
    static func todos(_ world: [AbstractValue]) -> [Todo] {
        zip(todoIds, world).map { id, value in
            switch value {
            case .brief:
                coverageTodo(id: id, title: id, taskType: .annualCalendarEvent,
                             windowStart: "2031-01-06", windowEnd: "2031-01-09")
            case .promo:
                coverageTodo(id: id, title: id, taskType: .trueFuzzyWindow,
                             windowStart: "2030-12-07", windowEnd: "2031-01-11")
            case .off:
                coverageTodo(id: id, title: id, taskType: .annualCalendarEvent,
                             windowStart: "2031-01-06", windowEnd: "2031-01-09", status: .done)
            }
        }
    }

    /// The model's Desired(world, day), tagged with the session that scheduled it.
    static func desired(_ world: [AbstractValue], day: Int, session: Int) -> Set<AbstractRequest> {
        let briefed = zip(todoIds, world).filter { $0.1 == .brief }.map(\.0)
        let promoted = zip(todoIds, world).filter { $0.1 == .promo }.map(\.0)
        var requests = Set(promoted.map { AbstractRequest(id: $0, body: [], day: day, session: session) })
        if !briefed.isEmpty {
            requests.insert(AbstractRequest(id: "B", body: briefed.sorted(), day: day, session: session))
        }
        return requests
    }

    /// briefing_today_repeating is B; <todo>_promoted_<date> is that Todo. Anything else keeps its raw
    /// identifier behind "?", so an unexpected request shows up as a mismatch instead of vanishing.
    static func abstractId(_ identifier: String) -> String {
        if identifier == briefingIdentifier { return "B" }
        for id in todoIds where identifier.hasPrefix("\(id)_promoted_") { return id }
        return "?" + identifier
    }

    static func project(_ request: NotificationSchedulingRequest) -> AbstractRequest {
        let id = abstractId(request.identifier)
        let body = id == "B"
            ? request.body.split(separator: "\n").compactMap { line in
                line.hasPrefix("• ") ? String(line.dropFirst(2)) : nil
            }.sorted()
            : []
        let session = request.userInfo["familyId"].flatMap { Int($0.replacingOccurrences(of: "family-", with: "")) } ?? 0
        return AbstractRequest(id: id, body: body, day: day(of: request.triggerDateComponents), session: session)
    }

    /// Civil days from 2031-01-06 to the trigger's date; -1 when the trigger has no date (a repeating one).
    static func day(of components: DateComponents) -> Int {
        guard let year = components.year, let month = components.month, let day = components.day else { return -1 }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? utc.timeZone
        guard let origin = utc.date(from: DateComponents(year: 2031, month: 1, day: 6)),
              let date = utc.date(from: DateComponents(year: year, month: month, day: day)) else { return -1 }
        return utc.dateComponents([.day], from: origin, to: date).day ?? -1
    }
}
