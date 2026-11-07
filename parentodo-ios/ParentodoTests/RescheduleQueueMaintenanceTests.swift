import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("RescheduleCoordinator — queue maintenance", .serialized)
struct RescheduleQueueMaintenanceTests {
    @Test("rescheduleOnForeground retries notifications whose previous scheduling failed", ProcessWideStateSerialized())
    @MainActor func retriesFailedScheduling() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        mock.addShouldThrow = ThrowingMockNotificationCenter.MockError()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let todo = coverageTodo(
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

    @Test("rescheduleOnForeground removes stale notifications on second call", ProcessWideStateSerialized())
    @MainActor func removesStaleNotifications() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)

        // First call with a todo — wait for coordinator's async Task to drain
        // fully (quiescence = no mutation for 200ms) so we capture the real
        // post-schedule state instead of racing a fixed-duration sleep.
        let todo1 = coverageTodo(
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
        let todo2 = coverageTodo(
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

    @Test("schedulePendingReschedule debounces multiple calls", ProcessWideStateSerialized())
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

    @Test("rescheduleOnForeground refreshes repeating notifications when content changes but identifier stays the same", ProcessWideStateSerialized())
    @MainActor func refreshesChangedRepeatingNotification() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()

        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        let repo = MockTodoRepository()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let todayString = fmt.string(from: Date())
        let todo = coverageTodo(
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
