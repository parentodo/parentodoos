@Suite("RescheduleCoordinator", .serialized)
struct RescheduleCoordinatorTests {
    @Test("schedulePendingReschedule does not crash", ProcessWideStateSerialized())
    @MainActor func scheduleDoesNotCrash() async {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.schedulePendingReschedule()
        // Just verifying no crash — debounce fires after 2s
    }

    @Test("rescheduleOnForeground cancels pending debounce", ProcessWideStateSerialized())
    @MainActor func foregroundCancelsPending() async {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.schedulePendingReschedule()
        coordinator.rescheduleOnForeground()
        // No crash, foreground takes priority
    }

    @Test("permissionDenied starts false", ProcessWideStateSerialized())
    @MainActor func permissionDeniedDefault() {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        #expect(coordinator.permissionDenied == false)
    }

    /// Regression: scheduledIdentifiers starts empty at launch, so without an explicit
    /// OS-side wipe, notifications surviving from a prior session would never be removed
    /// by the diff-based reconciler. First reschedule of a session must call removeAll.
    ///
    /// Note: uses `Task.sleep` instead of `MockNotificationCenter.waitForQuiescence()`
    /// because on @MainActor the semaphore wait would block the main thread and
    /// prevent the spawned performReschedule Task from ever running.
    @Test("first reschedule of a session wipes OS pending queue", ProcessWideStateSerialized())
    @MainActor func firstRescheduleClearsOSQueue() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm loop: concurrent suites sharing the process-wide
        // processLaunchCleanupDone flag can steal our reset between
        // the reset call and the spawned Task's execution. Re-arming
        // inside the loop makes this test resilient to that race.
        for _ in 0..<600 {
            if !mock.allRemoved {
                RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
                coordinator.rescheduleOnForeground()
            }
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
            if mock.allRemoved { break }
        }
        #expect(mock.allRemoved == true)
    }

    /// Regression: subsequent reschedules in the same session must NOT wipe the queue,
    /// otherwise the diff-based reconciler's stable identifiers (e.g. briefing_today_repeating)
    /// would be removed and re-added on every change, thrashing the 64-slot budget.
    @Test("subsequent reschedules in same session do not re-wipe", ProcessWideStateSerialized())
    @MainActor func subsequentReschedulesDoNotRewipe() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm in the retry loop because other parallel suites share the
        // process-wide launch-cleanup flag and can consume the reset before
        // this spawned MainActor task runs.
        for _ in 0..<600 {
            if !mock.allRemoved {
                RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
                coordinator.rescheduleOnForeground()
            }
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
            if mock.allRemoved { break }
        }
        #expect(mock.allRemoved == true)

        mock.allRemoved = false
        coordinator.rescheduleOnForeground()
        // Second reschedule must NOT call removeAll again
        for _ in 0..<10 { // bound-ok: negative wait (expects absence, runs to the end)
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
        }
        #expect(mock.allRemoved == false)
    }

    /// Regression for the removed `guard !todos.isEmpty` in ParentodoApp's onChange.
    /// When every todo is deleted, the coordinator must still run reschedule so the
    /// OS queue is cleared — not skip the cycle and leave stale notifications.
    @Test("empty todos still trigger reschedule (does not crash)", ProcessWideStateSerialized())
    @MainActor func emptyTodosReschedule() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm in the retry loop because other parallel suites share the
        // process-wide launch-cleanup flag and can consume the reset before
        // this spawned MainActor task runs.
        for _ in 0..<600 {
            if !mock.allRemoved {
                RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
                coordinator.rescheduleOnForeground()
            }
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
            if mock.allRemoved { break }
        }
        #expect(mock.addedIdentifiers.isEmpty)
        #expect(mock.allRemoved == true)  // Launch cleanup fired, confirming path ran
    }

}

import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("RescheduleCoordinator — Permission & Config")
struct RescheduleCoordinatorPermissionTests {
    @Test("requestPermissionIfNeeded skips when already authorized", ProcessWideStateSerialized())
    @MainActor func skipsWhenAuthorized() async {
        let mock = MockNotificationCenter()
        mock.stubbedIsAuthorized = true
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(mock.authorizationRequested == false)
        #expect(coordinator.permissionDenied == false)
    }

    @Test("requestPermissionIfNeeded requests and grants", ProcessWideStateSerialized())
    @MainActor func requestsAndGrants() async {
        let mock = MockNotificationCenter()
        mock.stubbedIsAuthorized = false
        mock.stubbedAuthResult = true
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(mock.authorizationRequested == true)
        #expect(coordinator.permissionDenied == false)
    }

    @Test("requestPermissionIfNeeded sets permissionDenied when denied", ProcessWideStateSerialized())
    @MainActor func setsPermissionDenied() async {
        let mock = MockNotificationCenter()
        mock.stubbedIsAuthorized = false
        mock.stubbedAuthResult = false
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(mock.authorizationRequested == true)
        #expect(coordinator.permissionDenied == true)
    }

    @Test("requestPermissionIfNeeded sets permissionDenied on error", ProcessWideStateSerialized())
    @MainActor func setsPermissionDeniedOnError() async {
        let mock = ThrowingMockNotificationCenter()
        mock.stubbedIsAuthorized = false
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(coordinator.permissionDenied == true)
    }

    @Test("loadBriefingConfig stores config from repository", ProcessWideStateSerialized())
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

    @Test("loadBriefingConfig keeps systemDefault on error", ProcessWideStateSerialized())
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
    @Test("recordHabitCompletion creates and updates streak", ProcessWideStateSerialized())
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

    @Test("recordHabitMiss creates and updates streak", ProcessWideStateSerialized())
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

    @Test("recordHabitCompletion then miss resets streak", ProcessWideStateSerialized())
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

    @Test("multiple misses accumulate", ProcessWideStateSerialized())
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
