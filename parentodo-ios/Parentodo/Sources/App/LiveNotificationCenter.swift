import Foundation
import UserNotifications

/// Production conformance of NotificationScheduling wrapping UNUserNotificationCenter.
/// Lives in App/ layer where all imports are allowed.
final class LiveNotificationCenter: NotificationScheduling, @unchecked Sendable {

    private let center = UNUserNotificationCenter.current()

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
    ) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = userInfo
        content.interruptionLevel = Self.resolvedInterruptionLevel(for: interruptionLevel)
        let trigger = UNCalendarNotificationTrigger(dateMatching: triggerDateComponents, repeats: repeats)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        try await center.add(request)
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
