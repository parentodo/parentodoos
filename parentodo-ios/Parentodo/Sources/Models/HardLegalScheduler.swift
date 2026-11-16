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

        static let all: [Self] = [
            Self(daysBeforeDeadline: 7, fireHour: 9, priority: .high, alertType: "t7"),
            Self(daysBeforeDeadline: 3, fireHour: 9, priority: .high, alertType: "t3"),
            Self(daysBeforeDeadline: 1, fireHour: 8, priority: .critical, alertType: "t1"),
            Self(daysBeforeDeadline: 0, fireHour: 8, priority: .critical, alertType: "t0")
        ]
    }

    private struct ScheduleContext {
        let deadlineDay: Date
        let now: Date
        let calendar: Calendar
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

        let calendar = NotificationCivilDate.calendar(in: calendar.timeZone)
        guard let deadline = NotificationCivilDate.parse(todo.windowEnd, timeZone: calendar.timeZone),
              let deadlineDay = calendar.dateInterval(of: .day, for: deadline)?.start,
              let nowDay = calendar.dateInterval(of: .day, for: now)?.start else {
            return []
        }

        let daysRemaining = calendar.dateComponents(
            [.day],
            from: nowDay,
            to: deadlineDay
        ).day ?? 0
        guard daysRemaining >= 0 else { return [] }
        let context = ScheduleContext(
            deadlineDay: deadlineDay,
            now: now,
            calendar: calendar
        )

        return AlertOffset.all.compactMap { offset in
            notificationDescriptor(
                for: offset,
                todo: todo,
                daysRemaining: daysRemaining,
                context: context
            )
        }
    }

    private static func notificationDescriptor(
        for offset: AlertOffset,
        todo: Todo,
        daysRemaining: Int,
        context: ScheduleContext
    ) -> NotificationDescriptor? {
        guard offset.daysBeforeDeadline <= daysRemaining else { return nil }
        let deadlineDay = context.deadlineDay
        let now = context.now
        let calendar = context.calendar

        guard let alertDay = calendar.date(byAdding: .day, value: -offset.daysBeforeDeadline, to: deadlineDay),
              let triggerDate = calendar.date(byAdding: .hour, value: offset.fireHour, to: alertDay) else {
            return nil
        }

        guard triggerDate > now else { return nil }

        let dateKey = NotificationCivilDate.key(for: alertDay, timeZone: calendar.timeZone)
        let identifier = "\(todo.id)_\(offset.alertType)_\(dateKey)"
        let (title, body) = notificationContent(
            for: offset,
            todoTitle: todo.title,
            daysRemaining: offset.daysBeforeDeadline
        )

        return NotificationDescriptor(
            identifier: identifier,
            title: title,
            body: body,
            triggerDate: triggerDate,
            cadence: .once,
            priority: offset.priority,
            categoryIdentifier: "hardLegalCategory",
            userInfo: [
                "todoId": todo.id,
                "alertType": offset.alertType,
                "taskType": TaskType.hardLegalDeadline.rawValue
            ]
        )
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
        daysRemaining: Int
    ) -> (title: String, body: String) {
        let text = DeadlineAlertText(
            daysBeforeDeadline: offset.daysBeforeDeadline,
            todoTitle: todoTitle,
            daysRemaining: daysRemaining
        )
        return (title: text.title, body: text.body)
    }
}

private struct DeadlineAlertText {
    let daysBeforeDeadline: Int
    let todoTitle: String
    let daysRemaining: Int

    var title: String {
        switch daysBeforeDeadline {
        case 0:
            return String(
                localized: "notification.hard_legal.t0.title",
                defaultValue: "Today is the deadline: \(todoTitle)",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case 1:
            return String(
                localized: "notification.hard_legal.t1.title",
                defaultValue: "Tomorrow: \(todoTitle)",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case 3:
            return String(
                localized: "notification.hard_legal.t3.title",
                defaultValue: "3 days left: \(todoTitle)",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case 7:
            return String(
                localized: "notification.hard_legal.t7.title",
                defaultValue: "1 week until: \(todoTitle)",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        default:
            return String(
                localized: "notification.hard_legal.default.title",
                defaultValue: "\(todoTitle) — deadline approaching",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        }
    }

    var body: String {
        switch daysBeforeDeadline {
        case 0:
            return String(
                localized: "notification.hard_legal.t0.body",
                defaultValue: "Today is your last day. Complete this now to meet the requirement.",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case 1:
            return String(
                localized: "notification.hard_legal.t1.body",
                defaultValue: """
                    One day left. Here's how to complete it: \
                    check the task details and prepare everything today.
                    """,
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case 3:
            return String(
                localized: "notification.hard_legal.t3.body",
                defaultValue: """
                    3 days until the deadline. Start early — \
                    review the steps needed to complete this task.
                    """,
                table: "Todos",
                bundle: NotificationText.bundle
            )
        case 7:
            return String(
                localized: "notification.hard_legal.t7.body",
                defaultValue: """
                    You have 7 days. Now is a good time to plan \
                    how you'll complete this before the deadline.
                    """,
                table: "Todos",
                bundle: NotificationText.bundle
            )
        default:
            return String(
                localized: "notification.hard_legal.default.body",
                defaultValue: "\(daysRemaining) days remaining. Plan ahead to meet this requirement on time.",
                table: "Todos",
                bundle: NotificationText.bundle
            )
        }
    }
}
