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
        #if DEBUG
        Self.writeDebugLog(
            "ADD id=\(identifier) repeats=\(repeats) " +
            "h:\(triggerDateComponents.hour ?? -1) " +
            "m:\(triggerDateComponents.minute ?? -1) " +
            "wd:\(triggerDateComponents.weekday ?? -1) " +
            "next=\(trigger.nextTriggerDate()?.description ?? "nil")"
        )
        #endif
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

    #if DEBUG
    private static func writeDebugLog(_ message: String) {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("notif_debug.log")
        let line = "\(Date()) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            let h = try? FileHandle(forWritingTo: url)
            h?.seekToEndOfFile()
            h?.write(data)
            h?.closeFile()
        } else {
            try? data.write(to: url)
        }
    }
    #endif
}
