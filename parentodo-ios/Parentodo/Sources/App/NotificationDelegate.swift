import Foundation
import UserNotifications
import OSLog

enum NotificationCategory {
    static let hardLegal = "hardLegalCategory"
    static let dailyHabit = "dailyHabitCategory"
    static let dailyHabitBatch = "dailyHabitBatchCategory"
    static let briefing = "briefingCategory"
}

enum NotificationAction {
    static let done = "doneAction"
    static let open = "openAction"
}

enum NotificationUserInfoKey {
    static let todoId = "todoId"
    static let track = "track"
    static let userId = "userId"
    static let familyId = "familyId"
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    private let logger = Logger(subsystem: "com.parentodo.app", category: "NotificationDelegate")

    override init() {
        super.init()
        UNUserNotificationCenter.current().setNotificationCategories(Self.registeredCategories())
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(
            notification.request.content.categoryIdentifier == NotificationCategory.briefing
                ? [] : [.banner, .sound, .badge]
        )
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        let request = response.notification.request
        guard let intent = Self.intent(
            actionIdentifier: response.actionIdentifier,
            requestIdentifier: "\(request.identifier)@\(response.notification.date.timeIntervalSince1970)",
            userInfo: request.content.userInfo
        ) else {
            logger.debug("Ignored unsupported or unscoped notification response")
            return
        }
        Task { @MainActor in
            NotificationResponseInbox.shared.enqueue(intent)
        }
    }

    static func intent(
        actionIdentifier: String,
        requestIdentifier: String,
        userInfo: [AnyHashable: Any]
    ) -> NotificationIntent? {
        guard let userId = userInfo[NotificationUserInfoKey.userId] as? String, !userId.isEmpty,
              let familyId = userInfo[NotificationUserInfoKey.familyId] as? String,
              !familyId.isEmpty else { return nil }
        let action: NotificationTodoAction
        switch actionIdentifier {
        case UNNotificationDefaultActionIdentifier, NotificationAction.open:
            action = .open
        case NotificationAction.done:
            action = .done
        default:
            return nil
        }
        let todoId = userInfo[NotificationUserInfoKey.todoId] as? String
        let destination: NotificationDestination
        if let todoId, !todoId.isEmpty {
            destination = .todo(id: todoId, action: action)
        } else {
            guard action == .open else { return nil }
            destination = .home
        }
        return NotificationIntent(
            requestIdentifier: requestIdentifier, userId: userId, familyId: familyId, destination: destination
        )
    }

    static func registeredCategories() -> Set<UNNotificationCategory> {
        let done = UNNotificationAction(
            identifier: NotificationAction.done,
            title: AppStrings.localized("notification.action.done", defaultValue: "Done"),
            options: [.authenticationRequired, .foreground]
        )
        let open = UNNotificationAction(
            identifier: NotificationAction.open,
            title: AppStrings.localized("notification.action.open", defaultValue: "Open"),
            options: [.foreground]
        )
        return [
            category(NotificationCategory.hardLegal, actions: [done, open]),
            category(NotificationCategory.dailyHabit, actions: [done, open]),
            category(NotificationCategory.dailyHabitBatch, actions: [open]),
            category(NotificationCategory.briefing, actions: [open]),
            category(PromotedTodoScheduler.categoryIdentifier, actions: [open])
        ]
    }

    private static func category(_ identifier: String, actions: [UNNotificationAction]) -> UNNotificationCategory {
        UNNotificationCategory(identifier: identifier, actions: actions, intentIdentifiers: [], options: [])
    }
}
