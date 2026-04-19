import Foundation

// MARK: - Notification Identifier (AC26)

/// Utilities for stable, structured notification identifiers.
///
/// Format: "{todoId}_{alertType}_{dateKey}"
/// - alertType examples: "hardLegal_T0", "hardLegal_T1", "habit_initial",
///   "habit_followup3h", "briefing_today", "briefing_this_week", "briefing_next_week"
/// - dateKey: "YYYY-MM-DD" for one-shot, "repeating" for repeats == true
enum NotificationIdentifier {

    // MARK: Building

    /// Build a stable identifier for a specific todo alert.
    static func make(todoId: String, alertType: String, dateKey: String) -> String {
        "\(todoId)_\(alertType)_\(dateKey)"
    }

    /// Date key from a concrete date (one-shot notifications).
    static func dateKey(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        return formatter.string(from: date)
    }

    /// Date key for repeating notifications.
    static let repeatingKey = "repeating"

    // MARK: Prefix-based bulk removal

    /// Returns the identifier prefix used to find all notifications for a todo.
    /// Use with `pendingNotificationRequests()` to find matches by prefix.
    static func prefix(for todoId: String) -> String {
        "\(todoId)_"
    }

    /// Filter identifiers belonging to a specific todo.
    static func identifiersForTodo(todoId: String, from identifiers: [String]) -> [String] {
        let p = prefix(for: todoId)
        return identifiers.filter { $0.hasPrefix(p) }
    }

    // MARK: Diff Helpers

    /// Identifiers in `new` that are not in `old` — should be scheduled.
    static func added(old: Set<String>, new: Set<String>) -> Set<String> {
        new.subtracting(old)
    }

    /// Identifiers in `old` that are not in `new` — should be removed.
    static func removed(old: Set<String>, new: Set<String>) -> Set<String> {
        old.subtracting(new)
    }
}
