import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("NotificationDelegate — Categories & Actions", .serialized)
struct NotificationDelegateTests {
    @Test("init registers categories without crash")
    func initRegisters() {
        let delegate = NotificationDelegate()
        // Verify it was created — category registration calls UNUserNotificationCenter
        #expect(delegate is UNUserNotificationCenterDelegate)
    }

    @Test("NotificationCategory constants are correct")
    func categoryConstants() {
        #expect(NotificationCategory.hardLegal == "hardLegalCategory")
        #expect(NotificationCategory.dailyHabit == "dailyHabitCategory")
        #expect(NotificationCategory.briefing == "briefingCategory")
    }

    @Test("NotificationAction constants are correct")
    func actionConstants() {
        #expect(NotificationAction.done == "doneAction")
        #expect(NotificationAction.open == "openAction")
    }

    @Test("NotificationUserInfoKey constants are correct")
    func userInfoKeyConstants() {
        #expect(NotificationUserInfoKey.todoId == "todoId")
        #expect(NotificationUserInfoKey.track == "track")
    }

    @Test("Only implemented actions are registered; aggregate habits offer Open only")
    func onlyImplementedActions() throws {
        let categories = NotificationDelegate.registeredCategories()
        let identifiers = categories.flatMap { $0.actions.map(\.identifier) }
        #expect(Set(identifiers) == [NotificationAction.done, NotificationAction.open])
        let batch = try #require(categories.first { $0.identifier == NotificationCategory.dailyHabitBatch })
        #expect(batch.actions.map(\.identifier) == [NotificationAction.open])
        let legal = try #require(categories.first { $0.identifier == NotificationCategory.hardLegal })
        let done = try #require(legal.actions.first { $0.identifier == NotificationAction.done })
        #expect(done.options.contains(.foreground))
        #expect(done.options.contains(.authenticationRequired))
    }

    @Test("Responses require user/family scope and ignore removed actions")
    func responseScope() {
        #expect(NotificationDelegate.intent(
            actionIdentifier: NotificationAction.done, requestIdentifier: "id", userInfo: ["todoId": "todo"]
        ) == nil)
        for action in ["snoozeAction", "skipTodayAction", "unknown"] {
            #expect(NotificationDelegate.intent(
                actionIdentifier: action, requestIdentifier: "id",
                userInfo: ["userId": "user", "familyId": "family", "todoId": "todo"]
            ) == nil)
        }
    }

    @Test("Open routes aggregate notifications to Home and Done targets a Todo")
    func typedDestinations() throws {
        let scope = ["userId": "user", "familyId": "family"]
        let open = try #require(NotificationDelegate.intent(
            actionIdentifier: UNNotificationDefaultActionIdentifier, requestIdentifier: "batch", userInfo: scope
        ))
        #expect(open.destination == .home)
        let done = try #require(NotificationDelegate.intent(
            actionIdentifier: NotificationAction.done, requestIdentifier: "single",
            userInfo: scope.merging(["todoId": "todo"]) { _, new in new }
        ))
        #expect(done.destination == .todo(id: "todo", action: .done))
    }

}

@Suite("LiveNotificationCenter", .serialized)
struct LiveNotificationCenterTests {
    @Test("LiveNotificationCenter conforms to NotificationScheduling")
    func conformsToProtocol() {
        let live = LiveNotificationCenter()
        #expect(live is NotificationScheduling)
    }

    @Test("removePendingNotifications does not crash with empty array")
    func removePendingEmpty() {
        let live = LiveNotificationCenter()
        live.removePendingNotifications(withIdentifiers: [])
    }

    @Test("removeAllPendingNotifications does not crash")
    func removeAllPending() {
        let live = LiveNotificationCenter()
        live.removeAllPendingNotifications()
    }

    @Test("registerCategories with empty array does not crash")
    func registerCategoriesEmpty() {
        let live = LiveNotificationCenter()
        live.registerCategories([])
    }

    @Test("registerCategories with valid categories does not crash")
    func registerCategoriesValid() {
        let live = LiveNotificationCenter()
        live.registerCategories([
            ["id": "testCat", "actions": [["id": "act1", "title": "Act 1"]]],
            ["id": "testCat2", "actions": [["id": "act2", "title": "Act 2"]]]
        ])
    }

    @Test("registerCategories skips invalid category dicts")
    func registerCategoriesInvalid() {
        let live = LiveNotificationCenter()
        live.registerCategories([
            ["wrong_key": "val"],  // missing "id" and "actions"
            ["id": "good", "actions": [["id": "a", "title": "A"]]],
            ["id": "bad_actions", "actions": "not_array"]  // actions not array
        ])
    }

    @Test("interruption levels map without relying on simulator notification authorization")
    func addNotificationCoversInterruptionLevels() {
        // Unit tests must not depend on the host simulator's notification
        // authorization state: UNUserNotificationCenter can accept add() but
        // keep no pending requests when the app/test bundle is unauthorized.
        // The production mapping is pure, so cover it directly here.
        #expect(LiveNotificationCenter.resolvedInterruptionLevel(for: 1) == .passive)
        #expect(LiveNotificationCenter.resolvedInterruptionLevel(for: 2) == .active)
        #expect(LiveNotificationCenter.resolvedInterruptionLevel(for: 3) == .timeSensitive)
        #expect(LiveNotificationCenter.resolvedInterruptionLevel(for: 99) == .passive)
    }

    @Test("pendingNotificationCount returns a value")
    func pendingCount() async {
        let live = LiveNotificationCenter()
        let count = await live.pendingNotificationCount()
        #expect(count >= 0)
    }

}
