import Foundation
import UserNotifications

/// Production conformance of NotificationScheduling wrapping UNUserNotificationCenter.
/// Lives in App/ layer where all imports are allowed.
final class LiveNotificationCenter: NotificationScheduling, @unchecked Sendable {

    private let center = UNUserNotificationCenter.current()

    func addNotification(_ request: NotificationSchedulingRequest) async throws {
        let content = Self.notificationContent(for: request)
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: request.triggerDateComponents,
            repeats: request.repeats
        )
        let notificationRequest = UNNotificationRequest(
            identifier: request.identifier,
            content: content,
            trigger: trigger
        )
        try await center.add(notificationRequest)
    }

    private static func notificationContent(
        for request: NotificationSchedulingRequest
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        content.categoryIdentifier = request.categoryIdentifier
        content.userInfo = request.userInfo
        content.interruptionLevel = resolvedInterruptionLevel(for: request.interruptionLevel)
        return content
    }

    nonisolated static func resolvedInterruptionLevel(for rawValue: Int) -> UNNotificationInterruptionLevel {
        switch rawValue {
        case 3: return .timeSensitive
        case 2: return .active
        default: return .passive
        }
    }

    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeAllPendingNotifications() {
        center.removeAllPendingNotificationRequests()
    }

    func removeAllDeliveredNotifications() {
        center.removeAllDeliveredNotifications()
    }

    func pendingNotificationCount() async -> Int {
        await center.pendingNotificationRequests().count
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    func isAuthorized() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized
    }

    func registerCategories(_ categories: [[String: Any]]) {
        var categorySet = Set<UNNotificationCategory>()
        for catDict in categories {
            guard let id = catDict["id"] as? String,
                  let actionDefs = catDict["actions"] as? [[String: String]] else { continue }
            let actions = actionDefs.compactMap { def -> UNNotificationAction? in
                guard let actionId = def["id"], let title = def["title"] else { return nil }
                return UNNotificationAction(identifier: actionId, title: title)
            }
            categorySet.insert(UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: []))
        }
        center.setNotificationCategories(categorySet)
    }

}

/// Precise authorization state: a refusal and an unanswered prompt need different treatment.
enum NotificationPermissionStatus: Sendable {
    case notDetermined
    case denied
    case authorized
}

/// Optional capability of the production wrapper. `NotificationScheduling` exposes only a Bool,
/// so conformers that cannot report a tri-state fall back to `isAuthorized()`.
protocol NotificationPermissionStatusProviding: Sendable {
    func permissionStatus() async -> NotificationPermissionStatus
}

extension LiveNotificationCenter: NotificationPermissionStatusProviding {
    func permissionStatus() async -> NotificationPermissionStatus {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .authorized
        @unknown default: return .denied
        }
    }
}
