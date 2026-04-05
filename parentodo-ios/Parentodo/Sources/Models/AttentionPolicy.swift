import Foundation
import UserNotifications

// MARK: - Attention Event

/// A scheduled attention event derived from a todo's window dates and precision.
/// No persistent storage — computed at runtime from todo data.
struct AttentionEvent: Sendable {
    enum Priority: String, Sendable {
        case low       // preview: "coming soon"
        case medium    // window open / nudge
        case high      // closing soon / exact day
        case urgent    // overdue
    }

    enum Kind: String, Sendable {
        case preview      // 2 days before window opens
        case windowOpen   // window start date
        case nudge        // midpoint of window (incomplete reminder)
        case closingSoon  // 2 days before window ends
        case overdue      // past window end
        case exactDay     // exact-day precision todos
    }

    let todoId: String
    let todoTitle: String
    let date: Date
    let kind: Kind
    let priority: Priority
}

// MARK: - AttentionPolicy

/// Derives attention events from todo data. Pure computation, no side effects.
enum AttentionPolicy {

    /// Generate attention events for a single todo.
    /// Exact-day todos get a single reminder. Fuzzy todos get escalating attention.
    static func events(for todo: Todo) -> [AttentionEvent] {
        guard todo.status == .open else { return [] }

        guard let startDate = Date.fromISODateString(todo.windowStart),
              let endDate = Date.fromISODateString(todo.windowEnd) else { return [] }

        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: startDate, to: endDate).day ?? 0

        if days == 0 {
            // Exact day: single reminder
            return [
                AttentionEvent(
                    todoId: todo.id, todoTitle: todo.title,
                    date: startDate, kind: .exactDay, priority: .high
                )
            ]
        }

        // Fuzzy window: escalating attention
        var result: [AttentionEvent] = []

        // Preview: 2 days before window opens
        if let preview = cal.date(byAdding: .day, value: -2, to: startDate) {
            result.append(AttentionEvent(
                todoId: todo.id, todoTitle: todo.title,
                date: preview, kind: .preview, priority: .low
            ))
        }

        // Window open
        result.append(AttentionEvent(
            todoId: todo.id, todoTitle: todo.title,
            date: startDate, kind: .windowOpen, priority: .medium
        ))

        // Nudge at midpoint
        let midDays = days / 2
        if midDays > 0, let midpoint = cal.date(byAdding: .day, value: midDays, to: startDate) {
            result.append(AttentionEvent(
                todoId: todo.id, todoTitle: todo.title,
                date: midpoint, kind: .nudge, priority: .medium
            ))
        }

        // Closing soon: 2 days before end (if window is > 4 days)
        if days > 4, let closingSoon = cal.date(byAdding: .day, value: -2, to: endDate) {
            result.append(AttentionEvent(
                todoId: todo.id, todoTitle: todo.title,
                date: closingSoon, kind: .closingSoon, priority: .high
            ))
        }

        // Overdue: day after window ends
        if let overdue = cal.date(byAdding: .day, value: 1, to: endDate) {
            result.append(AttentionEvent(
                todoId: todo.id, todoTitle: todo.title,
                date: overdue, kind: .overdue, priority: .urgent
            ))
        }

        return result
    }

    /// Generate events for all open todos, sorted by date.
    static func allEvents(todos: [Todo]) -> [AttentionEvent] {
        todos.flatMap { events(for: $0) }
            .sorted { $0.date < $1.date }
    }
}

// MARK: - Local Notification Scheduler

/// Schedules iOS local notifications from AttentionEvents.
/// Respects the 64 pending notification limit by scheduling only the nearest ones.
enum NotificationScheduler {

    private static let maxPendingNotifications = 60 // leave 4 slots for system use

    /// Re-schedule all notifications. Call on app launch and when todos change.
    static func reschedule(todos: [Todo]) {
        let center = UNUserNotificationCenter.current()

        // Remove all existing ParenTodo notifications
        center.removeAllPendingNotificationRequests()

        let events = AttentionPolicy.allEvents(todos: todos)

        // Filter to future events only
        let now = Date()
        let futureEvents = events.filter { $0.date > now }

        // Take only the nearest N events (iOS limit: 64 pending)
        let scheduled = Array(futureEvents.prefix(maxPendingNotifications))

        for event in scheduled {
            let content = UNMutableNotificationContent()
            content.title = notificationTitle(for: event)
            content.body = event.todoTitle
            content.sound = .default
            content.userInfo = ["todoId": event.todoId]

            // Set interruption level based on priority
            switch event.priority {
            case .urgent:
                content.interruptionLevel = .timeSensitive
            case .high:
                content.interruptionLevel = .active
            case .medium, .low:
                content.interruptionLevel = .passive
            }

            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: notificationTime(for: event)
            )
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: components,
                repeats: false
            )

            let request = UNNotificationRequest(
                identifier: "\(event.todoId)_\(event.kind.rawValue)",
                content: content,
                trigger: trigger
            )

            center.add(request) { error in
                if let error {
                    CrashLogger.debugLog("[Notifications] Failed to schedule: \(error)")
                }
            }
        }

        CrashLogger.debugLog("[Notifications] Scheduled \(scheduled.count) notifications")
    }

    /// Request notification permission
    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            CrashLogger.debugLog("[Notifications] Permission error: \(error)")
            return false
        }
    }

    // MARK: - Private

    private static func notificationTitle(for event: AttentionEvent) -> String {
        switch event.kind {
        case .exactDay:
            return "📌 Today's task"
        case .preview:
            return "📋 Coming up soon"
        case .windowOpen:
            return "🔔 Time to start"
        case .nudge:
            return "⏰ Reminder"
        case .closingSoon:
            return "⚠️ Deadline approaching"
        case .overdue:
            return "🚨 Overdue"
        }
    }

    /// Set notification time: 9 AM on the event date
    private static func notificationTime(for event: AttentionEvent) -> Date {
        var cal = Calendar.current
        cal.timeZone = .current
        var components = cal.dateComponents([.year, .month, .day], from: event.date)
        components.hour = 9
        components.minute = 0
        return cal.date(from: components) ?? event.date
    }
}
