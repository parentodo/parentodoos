import Foundation

// MARK: - Notification Scheduling Protocol

/// Protocol abstracting the notification center for testability.
/// Defined in Models with Foundation-only types.
/// Production conformance (UNUserNotificationCenter) is in Sources/App/.
/// Mock conformance is in the test target.
///
/// Methods use opaque types (Any/[String]) to avoid requiring UserNotifications import.
struct NotificationSchedulingRequest: Sendable {
    let identifier: String
    let title: String
    let body: String
    let triggerDateComponents: DateComponents
    let repeats: Bool
    let categoryIdentifier: String
    let userInfo: [String: String]
    let interruptionLevel: Int
}

protocol NotificationScheduling: Sendable {
    func addNotification(_ request: NotificationSchedulingRequest) async throws
    func removePendingNotifications(withIdentifiers identifiers: [String])
    func removeAllPendingNotifications()
    func removeAllDeliveredNotifications()
    func pendingNotificationCount() async -> Int
    func requestAuthorization() async throws -> Bool
    func isAuthorized() async -> Bool
    func registerCategories(_ categories: [[String: Any]])
}
