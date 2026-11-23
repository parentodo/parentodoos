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
/// Day 0 is the epoch (Monday 2031-01-06 by default) at 07:00 device time, before the 08:00 briefing and
/// the 09:00 promoted fire, so every request of a day triggers on that day. Dates are civil dates counted
/// from the epoch, and the zone is the device's; no process-wide time zone is changed (other suites run
/// beside this one). FSCHED_CONCRETIZER_EPOCH (yyyy-MM-dd) moves the epoch for an extra run of the
/// self-check in its own test process, e.g. with TZ set to a zone whose DST changes that day.
enum ReconcilerConcretizer {
    static let todoIds = ["t1", "t2"]
    static let briefingIdentifier = "briefing_today_repeating"

    static let epoch: DateComponents = {
        let raw = ProcessInfo.processInfo.environment["FSCHED_CONCRETIZER_EPOCH"] ?? "2031-01-06"
        let parts = raw.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return DateComponents(year: 2031, month: 1, day: 6) }
        return DateComponents(year: parts[0], month: parts[1], day: parts[2])
    }()

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        return calendar
    }()

    /// The civil date `offset` days after the epoch, as yyyy-MM-dd.
    static func civilDate(_ offset: Int) -> String {
        guard let origin = utc.date(from: epoch),
              let date = utc.date(byAdding: .day, value: offset, to: origin) else { return "" }
        let parts = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func now(day: Int) -> Date {
        let parts = civilDate(day).split(separator: "-").compactMap { Int($0) }
        return coverageDate(parts[0], parts[1], parts[2], hour: 7)
    }

    static func clock(day: @escaping @Sendable () -> Int) -> AppClock {
        AppClock(now: { now(day: day()) }, calendar: { Calendar(identifier: .gregorian) })
    }

    static func session(_ generation: Int) -> NotificationSession {
        NotificationSession(userId: "user-1", familyId: "family-\(generation)", generation: generation)
    }

    /// brief: a Guide Todo in today's briefing (window epoch...epoch+3, at most 7 days, so always exposed).
    /// promo: a Guide Todo whose fuzzy window ends within 7 days, so PromotionEngine promotes it.
    /// off: the briefing Todo, done.
    static func todos(_ world: [AbstractValue]) -> [Todo] {
        zip(todoIds, world).map { id, value in
            switch value {
            case .brief:
                coverageTodo(id: id, title: id, taskType: .annualCalendarEvent,
                             windowStart: civilDate(0), windowEnd: civilDate(3))
            case .promo:
                coverageTodo(id: id, title: id, taskType: .trueFuzzyWindow,
                             windowStart: civilDate(-30), windowEnd: civilDate(5))
            case .off:
                coverageTodo(id: id, title: id, taskType: .annualCalendarEvent,
                             windowStart: civilDate(0), windowEnd: civilDate(3), status: .done)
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

    /// Civil days from the epoch to the trigger's date; -1 when the trigger has no date (a repeating one).
    static func day(of components: DateComponents) -> Int {
        guard let year = components.year, let month = components.month, let day = components.day else { return -1 }
        guard let origin = utc.date(from: epoch),
              let date = utc.date(from: DateComponents(year: year, month: month, day: day)) else { return -1 }
        return utc.dateComponents([.day], from: origin, to: date).day ?? -1
    }
}
