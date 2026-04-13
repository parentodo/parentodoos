import Foundation

// MARK: - Hard Legal Deadline Scheduler (Track 1)

/// Schedules push notifications for todos with taskType == .hardLegalDeadline.
///
/// Schedule offsets from windowEnd: T-7, T-3, T-1, T-0.
/// If fewer days remain than the largest offset, only applicable offsets are emitted.
/// T-1 and T-0 fire at 08:00; others at 09:00 (quiet-hours override).
/// Priority: T-0/T-1 = critical, T-3/T-7 = high.
enum HardLegalScheduler {

    // MARK: - Alert Offset

    struct AlertOffset: Sendable {
        let daysBeforeDeadline: Int   // 0, 1, 3, 7
        let fireHour: Int             // 8 or 9
        let priority: NotificationPriority
        let alertType: String         // used in identifier

        static let all: [AlertOffset] = [
            AlertOffset(daysBeforeDeadline: 7, fireHour: 9, priority: .high,     alertType: "t7"),
            AlertOffset(daysBeforeDeadline: 3, fireHour: 9, priority: .high,     alertType: "t3"),
            AlertOffset(daysBeforeDeadline: 1, fireHour: 8, priority: .critical, alertType: "t1"),
            AlertOffset(daysBeforeDeadline: 0, fireHour: 8, priority: .critical, alertType: "t0"),
        ]
    }

    // MARK: - Public API

    /// Generate notification descriptors for a hard-legal-deadline todo.
    ///
    /// - Parameters:
    ///   - todo: The todo to schedule. Must have taskType == .hardLegalDeadline.
    ///   - now: The current date (injected for testability).
    ///   - calendar: Calendar to use for date arithmetic (defaults to current).
    /// - Returns: Array of descriptors, one per applicable offset. Empty if deadline has passed.
    static func schedule(
        for todo: Todo,
        now: Date,
        calendar: Calendar = .current
    ) -> [NotificationDescriptor] {
        guard todo.taskType == .hardLegalDeadline else { return [] }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        dateFormatter.timeZone = calendar.timeZone

        guard let deadline = dateFormatter.date(from: todo.windowEnd) else { return [] }

        // Deadline day at midnight — use start of day for offset arithmetic
        guard let deadlineDay = calendar.dateInterval(of: .day, for: deadline)?.start else { return [] }
        guard let nowDay = calendar.dateInterval(of: .day, for: now)?.start else { return [] }

        let daysRemaining = calendar.dateComponents([.day], from: nowDay, to: deadlineDay).day ?? 0

        // Deadline already passed
        guard daysRemaining >= 0 else { return [] }

        var descriptors: [NotificationDescriptor] = []

        for offset in AlertOffset.all {
            // Only emit if this alert hasn't already passed
            guard offset.daysBeforeDeadline <= daysRemaining else { continue }

            guard let alertDay = calendar.date(byAdding: .day, value: -offset.daysBeforeDeadline, to: deadlineDay),
                  let triggerDate = calendar.date(byAdding: .hour, value: offset.fireHour, to: alertDay)
            else { continue }

            // If trigger is in the past, skip
            guard triggerDate > now else { continue }

            let dateKey = dateFormatter.string(from: alertDay)
            let identifier = "\(todo.id)_\(offset.alertType)_\(dateKey)"

            let (title, body) = notificationContent(
                for: offset,
                todoTitle: todo.title,
                daysRemaining: offset.daysBeforeDeadline,
                deadline: deadline,
                calendar: calendar
            )

            descriptors.append(NotificationDescriptor(
                identifier: identifier,
                title: title,
                body: body,
                triggerDate: triggerDate,
                repeats: false,
                priority: offset.priority,
                categoryIdentifier: "hardLegalCategory",
                userInfo: [
                    "todoId": todo.id,
                    "alertType": offset.alertType,
                    "taskType": TaskType.hardLegalDeadline.rawValue
                ]
            ))
        }

        return descriptors
    }

    // MARK: - Snooze Tracking

    /// Returns true if the given descriptor represents a snoozeable alert.
    /// Only one snooze is allowed per notification (tracked externally by caller).
    static func isSnoozeable(_ descriptor: NotificationDescriptor) -> Bool {
        // T-7 and T-3 can be snoozed; T-1 and T-0 are urgent and non-snoozeable
        descriptor.userInfo["alertType"].map { $0 == "t7" || $0 == "t3" } ?? false
    }

    // MARK: - Content Helpers

    private static func notificationContent(
        for offset: AlertOffset,
        todoTitle: String,
        daysRemaining: Int,
        deadline: Date,
        calendar: Calendar
    ) -> (title: String, body: String) {
        switch offset.daysBeforeDeadline {
        case 0:
            return (
                title: "Today is the deadline: \(todoTitle)",
                body: "Today is your last day. Complete this now to meet the requirement."
            )
        case 1:
            return (
                title: "Tomorrow: \(todoTitle)",
                body: "One day left. Here's how to complete it: check the task details and prepare everything today."
            )
        case 3:
            return (
                title: "3 days left: \(todoTitle)",
                body: "3 days until the deadline. Start early — review the steps needed to complete this task."
            )
        case 7:
            return (
                title: "1 week until: \(todoTitle)",
                body: "You have 7 days. Now is a good time to plan how you'll complete this before the deadline."
            )
        default:
            return (
                title: "\(todoTitle) — deadline approaching",
                body: "\(daysRemaining) days remaining. Plan ahead to meet this requirement on time."
            )
        }
    }
}
