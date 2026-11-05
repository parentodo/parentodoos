import Foundation

// MARK: - Notification Priority

/// Priority level for a scheduled notification.
/// Ordered so that Comparable works: low < medium < high < critical.
enum NotificationPriority: Int, Comparable, Codable, Sendable {
    case low = 0
    case medium = 1
    case high = 2
    case critical = 3

    static func < (lhs: Self, rhs: Self) -> Bool {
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
    let cadence: NotificationCadence
    var repeats: Bool { cadence != .once }
    let priority: NotificationPriority
    /// "hardLegalCategory" or "dailyHabitCategory"
    let categoryIdentifier: String
    /// Arbitrary string metadata for action handling.
    let userInfo: [String: String]

    func triggerDateComponents(now: Date, calendar: Calendar = .current) -> DateComponents? {
        let components: Set<Calendar.Component>
        switch cadence {
        case .once:
            guard triggerDate >= now else { return nil }
            components = [.year, .month, .day, .hour, .minute]
        case .daily:
            components = [.hour, .minute]
        case .weekly:
            components = [.weekday, .hour, .minute]
        }
        return calendar.dateComponents(components, from: triggerDate)
    }
}
