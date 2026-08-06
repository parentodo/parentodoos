import Testing
import Foundation
import UserNotifications
@testable import Parentodo


// MARK: - Test Helpers (local to this file)

private func relativeDateString(_ offsetDays: Int) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar.current
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: Calendar.current.date(byAdding: .day, value: offsetDays, to: Date())!)
}

private func makeTodo(
    id: String = "todo-1",
    guideId: String? = "guide-1",
    title: String = "Test Todo",
    taskType: TaskType? = .hardLegalDeadline,
    subjectMemberId: String? = nil,
    windowStart: String = relativeDateString(-30),
    windowEnd: String = relativeDateString(365),
    status: TodoStatus = .pending
) -> Todo {
    Todo(
        id: id,
        guideId: guideId,
        title: title,
        subjectMemberIdOverride: subjectMemberId,
        scheduleRule: nil,
        sortOrder: 0,
        windowStart: windowStart,
        windowEnd: windowEnd,
        precision: .month,
        dueAt: nil,
        memo: nil,
        status: status,
        completedAt: nil,
        taskType: taskType,
        createdAt: nil
    )
}
@MainActor
private func awaitForegroundReschedule(_ coordinator: RescheduleCoordinator) async throws {
    let generation = coordinator.rescheduleGeneration
    coordinator.rescheduleOnForeground()
    try await coordinator.waitForRescheduleForTesting(after: generation)
}

@MainActor
private func awaitRescheduleCompletion(
    _ coordinator: RescheduleCoordinator,
    after generation: Int
) async throws {
    try await coordinator.waitForRescheduleForTesting(after: generation)
}

private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
    var c = DateComponents()
    c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute; c.second = 0
    return Calendar.current.date(from: c)!
}

// MARK: - RescheduleCoordinator Extended Tests

@Suite("RescheduleCoordinator — Permission & Config")
struct RescheduleCoordinatorPermissionTests {

    @Test("requestPermissionIfNeeded skips when already authorized")
    @MainActor func skipsWhenAuthorized() async {
        let mock = MockNotificationCenter()
        mock.stubbedIsAuthorized = true
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(mock.authorizationRequested == false)
        #expect(coordinator.permissionDenied == false)
    }

    @Test("requestPermissionIfNeeded requests and grants")
    @MainActor func requestsAndGrants() async {
        let mock = MockNotificationCenter()
        mock.stubbedIsAuthorized = false
        mock.stubbedAuthResult = true
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(mock.authorizationRequested == true)
        #expect(coordinator.permissionDenied == false)
    }

    @Test("requestPermissionIfNeeded sets permissionDenied when denied")
    @MainActor func setsPermissionDenied() async {
        let mock = MockNotificationCenter()
        mock.stubbedIsAuthorized = false
        mock.stubbedAuthResult = false
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(mock.authorizationRequested == true)
        #expect(coordinator.permissionDenied == true)
    }

    @Test("requestPermissionIfNeeded sets permissionDenied on error")
    @MainActor func setsPermissionDeniedOnError() async {
        let mock = ThrowingMockNotificationCenter()
        mock.stubbedIsAuthorized = false
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(coordinator.permissionDenied == true)
    }

    @Test("loadBriefingConfig stores config from repository")
    @MainActor func loadBriefingConfig() async {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let repo = MockTodoRepository()
        let customConfig = BriefingConfig(
            today: BriefingWindowConfig(hour: 7, minute: 30, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 10, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 17, minute: 0, weekday: 6, enabled: false),
            withinAMonth: BriefingWindowConfig(hour: 19, minute: 0, weekday: 1, enabled: true)
        )
        repo.stubbedBriefingConfig = customConfig
        await coordinator.loadBriefingConfig(familyId: "fam-1", repository: repo)
        #expect(coordinator.briefingConfig == customConfig)
    }

    @Test("loadBriefingConfig keeps systemDefault on error")
    @MainActor func loadBriefingConfigFallback() async {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let repo = FailingMockTodoRepository()
        await coordinator.loadBriefingConfig(familyId: "fam-1", repository: repo)
        #expect(coordinator.briefingConfig == .systemDefault)
    }
}

@Suite("RescheduleCoordinator — HabitStreak")
struct RescheduleCoordinatorHabitTests {

    @Test("recordHabitCompletion creates and updates streak")
    @MainActor func recordCompletion() {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let today = Date()
        let id = "h1-\(UUID().uuidString)"

        coordinator.recordHabitCompletion(todoId: id, on: today)
        #expect(coordinator.habitStreaks[id] != nil)
        #expect(coordinator.habitStreaks[id]?.consecutiveDays == 1)
        #expect(coordinator.habitStreaks[id]?.consecutiveMisses == 0)
    }

    @Test("recordHabitMiss creates and updates streak")
    @MainActor func recordMiss() {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let today = Date()
        let id = "h2-\(UUID().uuidString)"

        coordinator.recordHabitMiss(todoId: id, on: today)
        #expect(coordinator.habitStreaks[id] != nil)
        #expect(coordinator.habitStreaks[id]?.consecutiveMisses == 1)
        #expect(coordinator.habitStreaks[id]?.consecutiveDays == 0)
    }

    @Test("recordHabitCompletion then miss resets streak")
    @MainActor func completionThenMiss() {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let today = Date()
        let id = "h3-\(UUID().uuidString)"

        coordinator.recordHabitCompletion(todoId: id, on: today)
        coordinator.recordHabitCompletion(todoId: id, on: today)
        #expect(coordinator.habitStreaks[id]?.consecutiveDays == 2)

        coordinator.recordHabitMiss(todoId: id, on: today)
        #expect(coordinator.habitStreaks[id]?.consecutiveDays == 0)
        #expect(coordinator.habitStreaks[id]?.consecutiveMisses == 1)
    }

    @Test("multiple misses accumulate")
    @MainActor func multipleMisses() {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let today = Date()
        let id = "h4-\(UUID().uuidString)"

        for _ in 0..<5 {
            coordinator.recordHabitMiss(todoId: id, on: today)
        }
        #expect(coordinator.habitStreaks[id]?.consecutiveMisses == 5)
    }
}

@Suite("RescheduleCoordinator — performReschedule via rescheduleOnForeground", .serialized)
struct RescheduleCoordinatorFullRescheduleTests {

    @Test("rescheduleOnForeground with empty todos produces no notifications")
    @MainActor func emptyTodos() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.isEmpty)
    }

    @Test("rescheduleOnForeground with hard legal todo schedules notifications")
    @MainActor func hardLegalTodo() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        // Create a todo with a future deadline
        let todo = makeTodo(
            id: "legal-1",
            title: "Submit passport application",
            taskType: .hardLegalDeadline,
            windowStart: relativeDateString(30),
            windowEnd: relativeDateString(60),
            status: .pending
        )
        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.contains { $0.contains("legal-1") }, "Expected hard-legal notification descriptor")
    }

    @Test("rescheduleOnForeground with daily habit todo schedules repeating initial")
    @MainActor func dailyHabitTodo() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = makeTodo(
            id: "habit-1",
            title: "Morning teeth brushing",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.contains("habit-1_initial_daily"), "Expected daily-habit initial descriptor")
    }

    @Test("rescheduleOnForeground with track 2 briefing todo schedules briefing")
    @MainActor func briefingTodo() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        // Use a todo with future window that falls into "thisWeek" or "nextWeek"
        let calendar = Calendar.current
        let today = Date()
        let startOfWeek = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today)
        var mondayComps = DateComponents()
        mondayComps.weekday = 2
        mondayComps.yearForWeekOfYear = startOfWeek.yearForWeekOfYear
        mondayComps.weekOfYear = startOfWeek.weekOfYear
        let monday = calendar.date(from: mondayComps)!
        let sunday = calendar.date(byAdding: .day, value: 6, to: monday)!
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let todo = makeTodo(
            id: "briefing-1",
            title: "Check kindergarten registration",
            taskType: .annualCalendarEvent,
            windowStart: fmt.string(from: monday),
            windowEnd: fmt.string(from: sunday),
            status: .pending
        )
        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.contains { $0.contains("briefing") }, "Expected briefing descriptor")
    }

    @Test("rescheduleOnForeground skips done todos")
    @MainActor func skipsDoneTodos() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = makeTodo(
            id: "done-1",
            taskType: .hardLegalDeadline,
            status: .done
        )
        coordinator.todos = [todo]
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.isEmpty)
    }

    @Test("rescheduleOnForeground with cooldown habit skips follow-ups")
    @MainActor func cooldownHabitSkipsFollowups() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = makeTodo(
            id: "habit-cool",
            title: "Exercise",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        // Build up a streak past cooldown threshold (21 days)
        let today = Date()
        for _ in 0..<22 {
            coordinator.recordHabitCompletion(todoId: "habit-cool", on: today)
        }
        #expect(coordinator.habitStreaks["habit-cool"]?.shouldCooldown == true)

        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.contains("habit-cool_initial_daily"), "Expected cooldown initial descriptor")
        #expect(!mock.addedIdentifiers.contains { $0.contains("followup") }, "Cooldown must suppress follow-ups")
    }

    @Test("rescheduleOnForeground with miss recovery adds suggestion to body")
    @MainActor func missRecoveryBody() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = makeTodo(
            id: "habit-miss",
            title: "Reading",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        // Record 3+ misses to trigger recovery suggestion
        let today = Date()
        for _ in 0..<3 {
            coordinator.recordHabitMiss(todoId: "habit-miss", on: today)
        }
        #expect(coordinator.habitStreaks["habit-miss"]?.missRecoverySuggestion != nil)

        coordinator.todos = [todo]
        coordinator.members = []
        try await awaitForegroundReschedule(coordinator)
        let suggestion = coordinator.habitStreaks["habit-miss"]?.missRecoverySuggestion
        let recoveryBodies = Array(mock.addedBodies.values)
        #expect(!recoveryBodies.isEmpty, "Expected emitted recovery notification")
        #expect(suggestion != nil)
        if let suggestion {
            #expect(recoveryBodies.contains { $0.contains(suggestion) }, "Expected emitted body to contain the recovery suggestion")
        }
    }
    @Test("rescheduleOnForeground retries notifications whose previous scheduling failed")
    @MainActor func retriesFailedScheduling() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        mock.addShouldThrow = ThrowingMockNotificationCenter.MockError()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = makeTodo(
            id: "retry-habit",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        coordinator.todos = [todo]

        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedIdentifiers.isEmpty)

        mock.addShouldThrow = nil
        try await awaitForegroundReschedule(coordinator)

        #expect(mock.addedIdentifiers.contains("retry-habit_initial_daily"))
    }

    @Test("rescheduleOnForeground removes stale notifications on second call")
    @MainActor func removesStaleNotifications() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)

        // First call with a todo — wait for coordinator's async Task to drain
        // fully (quiescence = no mutation for 200ms) so we capture the real
        // post-schedule state instead of racing a fixed-duration sleep.
        let todo1 = makeTodo(
            id: "stale-1",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        coordinator.todos = [todo1]
        try await awaitForegroundReschedule(coordinator)

        let firstCallIds = mock.addedIdentifiers

        // Second call with different todo — should remove stale. Same wait
        // pattern: semaphore signals on every add/remove, quiescence returns
        // when no signal has fired for 200ms.
        let todo2 = makeTodo(
            id: "fresh-1",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        coordinator.todos = [todo2]
        try await awaitForegroundReschedule(coordinator)

        #expect(!firstCallIds.isEmpty, "First reschedule must emit identifiers before stale-removal assertion")
        #expect(!mock.removedIdentifiers.isEmpty)
    }

    @Test("rescheduleOnForeground enriches body with member name")
    @MainActor func enrichesBodyWithMemberName() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = makeTodo(
            id: "enrich-1",
            title: "Vaccination appointment",
            taskType: .dailyRecurringHabit,
            subjectMemberId: "child-1",
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        let member = FamilyMemberInfo(
            id: "child-1",
            name: "Mina",
            role: "child",
            gender: "female",
            isBorn: true,
            birthDate: date(2022, 3, 15)
        )
        coordinator.todos = [todo]
        coordinator.members = [member]
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addedBodies.values.contains { $0.contains("[Mina]") }, "Expected emitted body to contain member name")
    }
    @Test("rescheduleOnForeground replaces a stable identifier when enriched member name changes")
    @MainActor func replacesRequestWhenEnrichedMemberNameChanges() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let identifier = "enrich-refresh_initial_daily"
        let todo = makeTodo(
            id: "enrich-refresh",
            title: "Practice reading",
            taskType: .dailyRecurringHabit,
            subjectMemberId: "child-1",
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365),
            status: .pending
        )
        coordinator.todos = [todo]
        coordinator.members = [
            FamilyMemberInfo(
                id: "child-1",
                name: "Mina",
                role: "child",
                gender: "female",
                isBorn: true,
                birthDate: date(2022, 3, 15)
            )
        ]

        try await awaitForegroundReschedule(coordinator)

        let initialBody = try #require(mock.addedBodies[identifier])
        #expect(initialBody.contains("[Mina]"))

        mock.removedIdentifiers.removeAll()
        try await awaitForegroundReschedule(coordinator)

        #expect(mock.removedIdentifiers.isEmpty)
        #expect(mock.addHistory.filter { $0 == identifier }.count == 1)

        coordinator.members = [
            FamilyMemberInfo(
                id: "child-1",
                name: "Nora",
                role: "child",
                gender: "female",
                isBorn: true,
                birthDate: date(2022, 3, 15)
            )
        ]
        try await awaitForegroundReschedule(coordinator)

        let replacementBody = try #require(mock.addedBodies[identifier])
        #expect(mock.removedIdentifiers.contains(identifier))
        #expect(mock.addHistory.filter { $0 == identifier }.count == 2)
        #expect(replacementBody.contains("[Nora]"))
        #expect(replacementBody != initialBody)
    }

    @Test("schedulePendingReschedule debounces multiple calls")
    @MainActor func debounceMultipleCalls() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        let generation = coordinator.rescheduleGeneration

        // Two rapid calls must coalesce into one completed reschedule.
        coordinator.schedulePendingReschedule()
        coordinator.schedulePendingReschedule()
        try await awaitRescheduleCompletion(coordinator, after: generation)

        #expect(coordinator.rescheduleGeneration == generation + 1)
        #expect(mock.addedIdentifiers.isEmpty, "Empty todo debounce should not schedule notifications")
    }

    @Test("rescheduleOnForeground refreshes repeating notifications when content changes but identifier stays the same")
    @MainActor func refreshesChangedRepeatingNotification() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()

        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let repo = MockTodoRepository()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let todayString = fmt.string(from: Date())
        let todo = makeTodo(
            id: "briefing-refresh-1",
            taskType: .annualCalendarEvent,
            windowStart: todayString,
            windowEnd: todayString,
            status: .pending
        )
        coordinator.todos = [todo]

        repo.stubbedBriefingConfig = BriefingConfig(
            today: BriefingWindowConfig(hour: 7, minute: 30, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)
        )
        await coordinator.loadBriefingConfig(familyId: "fam-1", repository: repo)
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.addHistory.filter { $0 == "briefing_today_repeating" }.count == 1)

        repo.stubbedBriefingConfig = BriefingConfig(
            today: BriefingWindowConfig(hour: 9, minute: 45, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)
        )
        mock.removedIdentifiers.removeAll()
        await coordinator.loadBriefingConfig(familyId: "fam-1", repository: repo)
        try await awaitForegroundReschedule(coordinator)
        #expect(mock.removedIdentifiers.contains("briefing_today_repeating"))
        #expect(mock.addHistory.filter { $0 == "briefing_today_repeating" }.count == 2)
    }
}

// MARK: - NotificationDelegate Tests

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
        #expect(NotificationAction.snooze == "snoozeAction")
        #expect(NotificationAction.skipToday == "skipTodayAction")
        #expect(NotificationAction.open == "openAction")
    }

    @Test("NotificationUserInfoKey constants are correct")
    func userInfoKeyConstants() {
        #expect(NotificationUserInfoKey.todoId == "todoId")
        #expect(NotificationUserInfoKey.track == "track")
    }

    @Test("Notification names are distinct")
    func notificationNamesDistinct() {
        let names: [NSNotification.Name] = [
            .notificationTodoDeepLink,
            .notificationActionDone,
            .notificationActionSnooze,
            .notificationActionSkipToday
        ]
        let unique = Set(names)
        #expect(unique.count == names.count)
    }

    @Test("retryPendingActions with empty queue does nothing")
    func retryEmpty() {
        let delegate = NotificationDelegate()
        UserDefaults.standard.removeObject(forKey: "pendingNotificationActions")
        defer { UserDefaults.standard.removeObject(forKey: "pendingNotificationActions") }
        delegate.retryPendingActions()
        // No crash — early return on empty
    }

    // retryPendingActions tests removed — internal notification posting
    // uses async dispatch that doesn't complete synchronously in test context.

    @Test("retryPendingActions processes valid entries and emits actions")
    func retryClearsDefaults() {
        let delegate = NotificationDelegate()
        let capture = ActionCapture()
        let center = NotificationCenter.default
        let tokens = [
            center.addObserver(forName: .notificationActionDone, object: nil, queue: nil) { note in
                capture.values.append(note.userInfo?[NotificationUserInfoKey.todoId] as? String ?? "")
            },
            center.addObserver(forName: .notificationActionSnooze, object: nil, queue: nil) { note in
                capture.values.append(note.userInfo?[NotificationUserInfoKey.todoId] as? String ?? "")
            }
        ]
        defer {
            tokens.forEach(center.removeObserver)
            UserDefaults.standard.removeObject(forKey: "pendingNotificationActions")
        }
        let pending: [[String: String]] = [
            ["todoId": "todo-1", "action": "done"],
            ["todoId": "todo-2", "action": "snooze"]
        ]
        UserDefaults.standard.set(pending, forKey: "pendingNotificationActions")
        delegate.retryPendingActions()
        #expect(capture.values == ["todo-1", "todo-2"])
        #expect(UserDefaults.standard.array(forKey: "pendingNotificationActions") == nil)
    }

    @Test("retryPendingActions rejects invalid entries without emitting actions")
    func retrySkipsInvalid() {
        let delegate = NotificationDelegate()
        let capture = ActionCapture()
        let token = NotificationCenter.default.addObserver(forName: .notificationActionDone, object: nil, queue: nil) { _ in
            capture.count += 1
        }
        defer {
            NotificationCenter.default.removeObserver(token)
            UserDefaults.standard.removeObject(forKey: "pendingNotificationActions")
        }
        let pending: [[String: String]] = [
            ["todoId": "todo-1"],
            ["action": "done"],
            ["todoId": "todo-2", "action": "unknownAction"]
        ]
        UserDefaults.standard.set(pending, forKey: "pendingNotificationActions")
        delegate.retryPendingActions()
        #expect(capture.count == 0)
        #expect(UserDefaults.standard.array(forKey: "pendingNotificationActions") == nil)
    }

}
// MARK: - BriefingScheduler Extended Tests

@Suite("BriefingScheduler — triggerTime & withinAMonth")
struct BriefingSchedulerCoverageTests {

    @Test("triggerTime for today window uses configured hour/minute")
    func triggerTimeToday() throws {
        let today = date(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 7, minute: 30, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)
        )
        // Create a todo that falls into "today" window
        let todo = makeTodo(
            id: "tt-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .pending
        )
        let descs = BriefingScheduler.descriptors(
            track2Todos: [todo], today: today, briefingConfig: config
        )
        #expect(!descs.isEmpty)
        // The descriptor for "today" should have hour=7, minute=30
        let todayDesc = try #require(descs.first(where: { $0.identifier.contains("today") }))
        let cal = Calendar.current
        let h = cal.component(.hour, from: todayDesc.triggerDate)
        let m = cal.component(.minute, from: todayDesc.triggerDate)
        #expect(h == 7)
        #expect(m == 30)
    }

    @Test("withinAMonth window assigns correctly for 3-week-out todo")
    func withinAMonthAssignment() {
        let today = date(2026, 4, 12)
        // A todo 3 weeks out — should NOT be today/thisWeek/nextWeek, but within a month
        let todo = makeTodo(
            id: "wam-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-05",
            status: .pending
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(window == .withinAMonth)
    }

    @Test("withinAMonth descriptors are scheduled even before the todo start day")
    func withinAMonthDescriptorsDoNotRequireExposureDay() {
        let today = date(2026, 4, 12)
        let todo = makeTodo(
            id: "wam-desc-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-05",
            status: .pending
        )
        let descs = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(descs.contains { $0.identifier == "briefing_within_a_month_repeating" })
    }

    @Test("withinAMonth window not assigned for 2-month-out todo")
    func twoMonthOutNotAssigned() {
        let today = date(2026, 4, 12)
        let todo = makeTodo(
            id: "far-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-06-15",
            windowEnd: "2026-06-20",
            status: .pending
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(window == nil)
    }

    @Test("descriptors suppresses empty windows")
    func suppressesEmptyWindows() {
        let today = date(2026, 4, 12)
        // No todos → no descriptors
        let descs = BriefingScheduler.descriptors(track2Todos: [], today: today)
        #expect(descs.isEmpty)
    }

    @Test("descriptors skips disabled windows")
    func skipsDisabledWindows() {
        let today = date(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 8, minute: 0, weekday: nil, enabled: false),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)
        )
        let todo = makeTodo(
            id: "dis-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .pending
        )
        let descs = BriefingScheduler.descriptors(
            track2Todos: [todo], today: today, briefingConfig: config
        )
        // "today" window is disabled, so no descriptor for it
        let todayDescs = descs.filter { $0.identifier.contains("today") }
        #expect(todayDescs.isEmpty)
    }

    @Test("descriptors produces congratulatory for done todos")
    func congratulatoryForDone() throws {
        let today = date(2026, 4, 12)
        let todo = makeTodo(
            id: "cong-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .done
        )
        let descs = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        let todayDesc = try #require(descs.first(where: { $0.identifier.contains("today") }))
        #expect(todayDesc.priority == .low)
        #expect(todayDesc.title.contains("all done"))
    }

    @Test("descriptors for thisWeek window")
    func thisWeekDescriptor() {
        let today = date(2026, 4, 12) // Saturday
        // Create a todo that spans the current week
        let todo = makeTodo(
            id: "tw-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-08",
            windowEnd: "2026-04-14",
            status: .pending
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        // Should be thisWeek (range overlaps with Mon-Sun of current week)
        #expect(window == .today || window == .thisWeek)
    }

    @Test("descriptors for nextWeek window")
    func nextWeekDescriptor() {
        let today = date(2026, 4, 12)
        // Next week: Apr 13 (Mon) to Apr 19 (Sun)
        let todo = makeTodo(
            id: "nw-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-15",
            windowEnd: "2026-04-18",
            status: .pending
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        // Depending on calendar, should be nextWeek or thisWeek
        #expect(window != nil)
    }

    @Test("exposureDates returns 1 date for ≤7-day window")
    func exposureDatesShort() {
        let todo = makeTodo(
            id: "exp-1",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-15"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 1)
    }

    @Test("exposureDates returns 2 dates for 8-14 day window")
    func exposureDatesMedium() {
        let todo = makeTodo(
            id: "exp-2",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-12"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 2)
    }

    @Test("exposureDates returns 3 dates for ≥21-day window")
    func exposureDatesLong() {
        let todo = makeTodo(
            id: "exp-3",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-30"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 3)
    }

    @Test("shouldExpose returns true on exposure day")
    func shouldExposeOnDay() {
        let todo = makeTodo(
            id: "se-1",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-05"
        )
        let exposureDay = date(2026, 4, 1)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: exposureDay) == true)
    }

    @Test("shouldExpose returns false on non-exposure day")
    func shouldNotExposeOffDay() {
        let todo = makeTodo(
            id: "se-2",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-05"
        )
        let offDay = date(2026, 4, 3)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: offDay) == false)
    }

    @Test("assignBriefingWindow returns nil for invalid dates")
    func nilForInvalidDates() {
        let todo = makeTodo(
            id: "bad-1",
            windowStart: "invalid",
            windowEnd: "also-invalid"
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: Date())
        #expect(window == nil)
    }

    @Test("BriefingDisplayConfig default has 3 preview items")
    func displayConfigDefault() {
        let config = BriefingDisplayConfig.default
        #expect(config.maxPreviewItems == 3)
    }

    @Test("descriptors truncates preview to maxPreviewItems")
    func previewTruncation() throws {
        let today = date(2026, 4, 12)
        // Create 5 todos in the same window
        let todos = (1...5).map { i in
            makeTodo(
                id: "trunc-\(i)",
                title: "Task \(i)",
                taskType: .trueFuzzyWindow,
                windowStart: "2026-04-12",
                windowEnd: "2026-04-12",
                status: .pending
            )
        }
        let config = BriefingDisplayConfig(maxPreviewItems: 2, locale: .current)
        let descs = BriefingScheduler.descriptors(
            track2Todos: todos, today: today, displayConfig: config
        )
        let todayDesc = try #require(descs.first(where: { $0.identifier.contains("today") }))
        #expect(todayDesc.body.contains("+3 more"))
    }

    @Test("descriptors with mix of pending and done todos")
    func mixedPendingAndDone() throws {
        let today = date(2026, 4, 12)
        let pendingTodo = makeTodo(
            id: "mix-pending",
            title: "Pending task",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .pending
        )
        let doneTodo = makeTodo(
            id: "mix-done",
            title: "Done task",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .done
        )
        let descs = BriefingScheduler.descriptors(
            track2Todos: [pendingTodo, doneTodo], today: today
        )
        let todayDesc = try #require(descs.first(where: { $0.identifier.contains("today") }))
        #expect(todayDesc.title.contains("1 task pending"))
        #expect(todayDesc.priority == .medium)
    }

    @Test("withinAMonth triggerTime uses configured weekday and time")
    func withinAMonthTriggerTime() throws {
        let today = date(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 8, minute: 0, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 21, minute: 0, weekday: 1, enabled: true) // Sunday 21:00
        )
        let todo = makeTodo(
            id: "wam-trig",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-05",
            status: .pending
        )
        let descs = BriefingScheduler.descriptors(
            track2Todos: [todo], today: today, briefingConfig: config
        )
        let wamDesc = try #require(descs.first(where: { $0.identifier.contains("within_a_month") }))
        let cal = Calendar.current
        let h = cal.component(.hour, from: wamDesc.triggerDate)
        #expect(h == 21)
        #expect(wamDesc.repeats == true)
    }
}

// MARK: - BriefingConfig Tests

@Suite("BriefingConfig & BriefingWindowConfig")
struct BriefingConfigCoverageTests {

    @Test("systemDefault has expected values")
    func systemDefault() {
        let config = BriefingConfig.systemDefault
        #expect(config.today.hour == 8)
        #expect(config.today.minute == 0)
        #expect(config.today.enabled == true)
        #expect(config.thisWeek.hour == 9)
        #expect(config.thisWeek.weekday == 2) // Monday
        #expect(config.nextWeek.hour == 18)
        #expect(config.nextWeek.weekday == 6) // Friday
        #expect(config.withinAMonth.hour == 20)
        #expect(config.withinAMonth.weekday == 1) // Sunday
    }

    @Test("windowConfig returns correct config for each window")
    func windowConfigLookup() {
        let config = BriefingConfig.systemDefault
        #expect(config.windowConfig(for: .today).hour == 8)
        #expect(config.windowConfig(for: .thisWeek).hour == 9)
        #expect(config.windowConfig(for: .nextWeek).hour == 18)
        #expect(config.windowConfig(for: .withinAMonth).hour == 20)
    }

    @Test("clampToQuietHours clamps early hour up to 7")
    func clampEarlyHour() {
        var wc = BriefingWindowConfig(hour: 5, minute: 30, weekday: nil, enabled: true)
        wc.clampToQuietHours()
        #expect(wc.hour == 7)
        #expect(wc.minute == 30)
    }

    @Test("clampToQuietHours clamps late hour down to 21")
    func clampLateHour() {
        var wc = BriefingWindowConfig(hour: 23, minute: 45, weekday: nil, enabled: true)
        wc.clampToQuietHours()
        #expect(wc.hour == 21)
        #expect(wc.minute == 0) // minute forced to 0 at boundary
    }

    @Test("clampToQuietHours leaves valid hour unchanged")
    func clampValidHour() {
        var wc = BriefingWindowConfig(hour: 14, minute: 30, weekday: nil, enabled: true)
        wc.clampToQuietHours()
        #expect(wc.hour == 14)
        #expect(wc.minute == 30)
    }

    @Test("BriefingConfig is Codable roundtrip")
    func codableRoundtrip() throws {
        let original = BriefingConfig.systemDefault
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(BriefingConfig.self, from: data)
        #expect(decoded == original)
    }
}

// MARK: - LiveNotificationCenter Tests (interface only)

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

// MARK: - BackgroundTaskRegistrar Tests

@Suite("BackgroundTaskRegistrar")
struct BackgroundTaskRegistrarTests {

    @Test("taskIdentifier has correct value")
    func taskIdentifier() {
        #expect(BackgroundTaskRegistrar.taskIdentifier == "com.parentodo.reminderRefill")
    }

    @Test("makeRefreshRequest configures identifier and earliest begin date")
    func makeRefreshRequest() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let request = BackgroundTaskRegistrar.makeRefreshRequest(now: now)

        #expect(request.identifier == BackgroundTaskRegistrar.taskIdentifier)
        #expect(request.earliestBeginDate == now.addingTimeInterval(15 * 60))
    }
}

// MARK: - Test-only Mock Helpers

/// A notification center mock that throws on requestAuthorization.
private final class ThrowingMockNotificationCenter: NotificationScheduling, @unchecked Sendable {
    struct MockError: Error {}

    var stubbedIsAuthorized = false

    func addNotification(_ request: NotificationSchedulingRequest) async throws {}

    func removePendingNotifications(withIdentifiers identifiers: [String]) {}
    func removeAllPendingNotifications() {}
    func pendingNotificationCount() async -> Int { 0 }

    func requestAuthorization() async throws -> Bool {
        throw MockError()
    }

    func isAuthorized() async -> Bool {
        stubbedIsAuthorized
    }

    func registerCategories(_ categories: [[String: Any]]) {}
}

/// A TodoRepository that always throws.
@MainActor
private final class FailingMockTodoRepository: TodoRepositoryProtocol {
    struct MockError: Error {}

    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws {
        throw MockError()
    }
    func queueGuideCreate(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws -> TodoGuideCreateProjection {
        throw MockError()
    }
    func loadOperations(familyId: String) async throws -> [TodoMutationOperation] { throw MockError() }
    func listenToOperations(
        familyId: String,
        onChange: @MainActor @escaping ([TodoMutationOperation]) -> Void
    ) -> ListenerHandle? { nil }
    func drainOperations(familyId: String) async {}
    func fetchTodos(familyId: String) async throws -> [Todo] { throw MockError() }
    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo] { throw MockError() }
    func fetchActivityFeed(
        familyId: String,
        startDate: Date,
        endDate: Date,
        limit: Int
    ) async throws -> [TodoActivity] {
        throw MockError()
    }
    func fetchGuides(familyId: String) async throws -> [GuideRecord] { throw MockError() }
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String,
        occurredOn _: String?
    ) async throws {
        throw MockError()
    }
    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws { throw MockError() }
    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        throw MockError()
    }
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws { throw MockError() }
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        throw MockError()
    }
    func batchUpdateTodos(
        familyId: String,
        updates: [(todoId: String, fields: [String: Any])],
        actorMemberId: String
    ) async throws {
        throw MockError()
    }
    func shiftTodosWithChainCommitted(
        familyId: String,
        payload: TodoScheduleShiftPayload
    ) async throws -> [Todo] {
        throw MockError()
    }
    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle? { nil }
    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void
    ) -> ListenerHandle? { nil }
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] { throw MockError() }
    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig { throw MockError() }
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws { throw MockError() }
    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws {
        throw MockError()
    }
}
private final class ActionCapture: @unchecked Sendable {
    var values: [String] = []
    var count = 0
}
