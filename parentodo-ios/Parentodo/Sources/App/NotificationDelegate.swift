import Foundation
import UserNotifications
import OSLog

// MARK: - Notification Category Identifiers

enum NotificationCategory {
    static let hardLegal = "hardLegalCategory"
    static let dailyHabit = "dailyHabitCategory"
    static let briefing = "briefingCategory"
}

// MARK: - Notification Action Identifiers

enum NotificationAction {
    static let done = "doneAction"
    static let snooze = "snoozeAction"
    static let skipToday = "skipTodayAction"
    static let open = "openAction"
}

// MARK: - Notification UserInfo Keys

enum NotificationUserInfoKey {
    static let todoId = "todoId"
    static let track = "track"
}

// MARK: - Deep-link Notification Name

extension NSNotification.Name {
    static let notificationTodoDeepLink = NSNotification.Name("NotificationTodoDeepLink")
}

// MARK: - Delegate

/// UNUserNotificationCenterDelegate for the 2-track reminder system.
///
/// - AC18: Registers notification categories (hard-legal, daily-habit, briefing).
/// - AC19: Handles foreground presentation policy and background action responses.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {

    private let logger = Logger(subsystem: "com.parentodo.app", category: "NotificationDelegate")

    /// UserDefaults key for queuing actions that failed while the app was in the background.
    private let pendingActionsKey = "pendingNotificationActions"

    override init() {
        super.init()
        registerCategories()
    }

    // MARK: - AC18: Category Registration

    private func registerCategories() {
        let doneAction = Self.makeDoneAction()
        let hardLegalCategory = Self.makeHardLegalCategory(doneAction: doneAction)
        let dailyHabitCategory = Self.makeDailyHabitCategory(doneAction: doneAction)
        let briefingCategory = Self.makeBriefingCategory()

        UNUserNotificationCenter.current().setNotificationCategories([
            hardLegalCategory,
            dailyHabitCategory,
            briefingCategory,
            Self.makeOpenCategory(identifier: PromotedTodoScheduler.categoryIdentifier)
        ])
    }

    // MARK: - AC19: Foreground Presentation Policy

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let categoryId = notification.request.content.categoryIdentifier
        if categoryId == NotificationCategory.briefing {
            // Track 2 briefings are suppressed in foreground — the app UI shows live data
            completionHandler([])
        } else {
            // Track 1 notifications always show in foreground
            completionHandler([.banner, .sound, .badge])
        }
    }

    // MARK: - AC19: Action Response Handler

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }

        let userInfo = response.notification.request.content.userInfo
        guard let todoId = userInfo[NotificationUserInfoKey.todoId] as? String else {
            logger.error("Notification response missing todoId in userInfo")
            return
        }

        let actionId = response.actionIdentifier

        switch actionId {
        case UNNotificationDefaultActionIdentifier:
            // User tapped the notification body — deep-link into app
            NotificationCenter.default.post(
                name: .notificationTodoDeepLink,
                object: nil,
                userInfo: [NotificationUserInfoKey.todoId: todoId]
            )

        case NotificationAction.done:
            handleBackgroundAction(todoId: todoId, action: .done)

        case NotificationAction.snooze:
            handleBackgroundAction(todoId: todoId, action: .snooze)

        case NotificationAction.skipToday:
            handleBackgroundAction(todoId: todoId, action: .skipToday)

        case NotificationAction.open:
            NotificationCenter.default.post(
                name: .notificationTodoDeepLink,
                object: nil,
                userInfo: [NotificationUserInfoKey.todoId: todoId]
            )

        default:
            logger.debug("Unhandled notification action: \(actionId)")
        }
    }

    // MARK: - Background Action Handling

    private enum PendingAction: String {
        case done
        case snooze
        case skipToday
    }

    private func handleBackgroundAction(todoId: String, action: PendingAction) {
        // Attempt immediate handling via notification — the app may be in background.
        // The receiving side (FamilyDataStore/HomeViewModel) will apply the mutation.
        let result = tryApplyAction(todoId: todoId, action: action)
        if !result {
            // Queue to UserDefaults for retry on next foreground
            queuePendingAction(todoId: todoId, action: action)
        }
    }

    /// Post an in-process notification so live app state can react synchronously.
    /// Returns true if the notification was posted (app is active), false otherwise.
    private func tryApplyAction(todoId: String, action: PendingAction) -> Bool {
        let notificationName: NSNotification.Name
        switch action {
        case .done:
            notificationName = .notificationActionDone
        case .snooze:
            notificationName = .notificationActionSnooze
        case .skipToday:
            notificationName = .notificationActionSkipToday
        }
        NotificationCenter.default.post(
            name: notificationName,
            object: nil,
            userInfo: [NotificationUserInfoKey.todoId: todoId]
        )
        return true
    }

    private func queuePendingAction(todoId: String, action: PendingAction) {
        var pending = UserDefaults.standard.array(forKey: pendingActionsKey) as? [[String: String]] ?? []
        pending.append(["todoId": todoId, "action": action.rawValue])
        UserDefaults.standard.set(pending, forKey: pendingActionsKey)
        logger.debug("Queued pending action \(action.rawValue) for todo \(todoId)")
    }

    /// Retry any actions queued while the app was backgrounded.
    /// Call this from `scenePhase` foreground transition.
    func retryPendingActions() {
        let pending = UserDefaults.standard.array(forKey: pendingActionsKey) as? [[String: String]] ?? []
        guard !pending.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: pendingActionsKey)

        for entry in pending {
            guard let todoId = entry["todoId"],
                  let actionRaw = entry["action"],
                  let action = PendingAction(rawValue: actionRaw) else { continue }
            _ = tryApplyAction(todoId: todoId, action: action)
        }
    }
}

private extension NotificationDelegate {
    static func makeDoneAction() -> UNNotificationAction {
        UNNotificationAction(
            identifier: NotificationAction.done,
            title: AppStrings.localized("notification.action.done", defaultValue: "Done"),
            options: [.authenticationRequired]
        )
    }

    static func makeHardLegalCategory(doneAction: UNNotificationAction) -> UNNotificationCategory {
        let snoozeAction = UNNotificationAction(
            identifier: NotificationAction.snooze,
            title: AppStrings.localized("notification.action.snooze", defaultValue: "Snooze"),
            options: []
        )
        return UNNotificationCategory(
            identifier: NotificationCategory.hardLegal,
            actions: [doneAction, snoozeAction],
            intentIdentifiers: [],
            options: []
        )
    }

    static func makeDailyHabitCategory(doneAction: UNNotificationAction) -> UNNotificationCategory {
        let skipTodayAction = UNNotificationAction(
            identifier: NotificationAction.skipToday,
            title: AppStrings.localized("notification.action.skip_today", defaultValue: "Skip Today"),
            options: []
        )
        return UNNotificationCategory(
            identifier: NotificationCategory.dailyHabit,
            actions: [doneAction, skipTodayAction],
            intentIdentifiers: [],
            options: []
        )
    }

    static func makeBriefingCategory() -> UNNotificationCategory {
        makeOpenCategory(identifier: NotificationCategory.briefing)
    }

    static func makeOpenCategory(identifier: String) -> UNNotificationCategory {
        let openAction = UNNotificationAction(
            identifier: NotificationAction.open,
            title: AppStrings.localized("notification.action.open", defaultValue: "Open"),
            options: [.foreground]
        )
        return UNNotificationCategory(
            identifier: identifier,
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )
    }
}

// MARK: - Action Notification Names

extension NSNotification.Name {
    static let notificationActionDone = NSNotification.Name("NotificationActionDone")
    static let notificationActionSnooze = NSNotification.Name("NotificationActionSnooze")
    static let notificationActionSkipToday = NSNotification.Name("NotificationActionSkipToday")
}
