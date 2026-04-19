import Foundation

// MARK: - Notification Scheduling Protocol

/// Protocol abstracting the notification center for testability.
/// Defined in Models with Foundation-only types.
/// Production conformance (UNUserNotificationCenter) is in Sources/App/.
/// Mock conformance is in the test target.
///
/// Methods use opaque types (Any/[String]) to avoid requiring UserNotifications import.
protocol NotificationScheduling: Sendable {
    // swiftlint:disable:next function_parameter_count
    func addNotification(
        identifier: String,
        title: String,
        body: String,
        triggerDateComponents: DateComponents,
        repeats: Bool,
        categoryIdentifier: String,
        userInfo: [String: String],
        interruptionLevel: Int
    ) async throws
    func removePendingNotifications(withIdentifiers identifiers: [String])
    func removeAllPendingNotifications()
    func pendingNotificationCount() async -> Int
    func requestAuthorization() async throws -> Bool
    func isAuthorized() async -> Bool
    func registerCategories(_ categories: [[String: Any]])
}
