import Foundation

// MARK: - Notification Priority

/// Priority level for a scheduled notification.
/// Ordered so that Comparable works: low < medium < high < critical.
enum NotificationPriority: Int, Comparable, Codable, Sendable {
    case low = 0
    case medium = 1
    case high = 2
    case critical = 3

    static func < (lhs: NotificationPriority, rhs: NotificationPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - Notification Descriptor

/// A pure-model description of a push notification to be scheduled.
/// Schedulers produce these; a higher layer converts them to UNNotificationRequest.
struct NotificationDescriptor: Sendable {
    /// Unique identifier: "{todoId}_{alertType}_{dateKey}"
    let identifier: String
    let title: String
    let body: String
    /// When the notification should fire.
    let triggerDate: Date
    /// True for daily-habit initial alert (UNTimeIntervalNotificationTrigger repeats).
    let repeats: Bool
    let priority: NotificationPriority
    /// "hardLegalCategory" or "dailyHabitCategory"
    let categoryIdentifier: String
    /// Arbitrary string metadata for action handling.
    let userInfo: [String: String]
}
