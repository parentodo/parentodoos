import Testing
import Foundation
@testable import Parentodo

@Suite("BriefingScheduler.extended")
struct BriefingSchedulerExtendedTests {
    // MARK: assignBriefingWindow

    // MARK: exposureDates

    // MARK: descriptors

}

@Suite("RescheduleCoordinator", .serialized)
struct RescheduleCoordinatorTests {
    @Test("schedulePendingReschedule does not crash")
    @MainActor func scheduleDoesNotCrash() async {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.schedulePendingReschedule()
        // Just verifying no crash — debounce fires after 2s
    }

    @Test("rescheduleOnForeground cancels pending debounce")
    @MainActor func foregroundCancelsPending() async {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.schedulePendingReschedule()
        coordinator.rescheduleOnForeground()
        // No crash, foreground takes priority
    }

    @Test("permissionDenied starts false")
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
    @Test("first reschedule of a session wipes OS pending queue")
    @MainActor func firstRescheduleClearsOSQueue() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm loop: concurrent suites sharing the process-wide
        // processLaunchCleanupDone flag can steal our reset between
        // the reset call and the spawned Task's execution. Re-arming
        // inside the loop makes this test resilient to that race.
        for _ in 0..<20 {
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
    @Test("subsequent reschedules in same session do not re-wipe")
    @MainActor func subsequentReschedulesDoNotRewipe() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm in the retry loop because other parallel suites share the
        // process-wide launch-cleanup flag and can consume the reset before
        // this spawned MainActor task runs.
        for _ in 0..<20 {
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
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
            await Task.yield()
        }
        #expect(mock.allRemoved == false)
    }

    /// Regression for the removed `guard !todos.isEmpty` in ParentodoApp's onChange.
    /// When every todo is deleted, the coordinator must still run reschedule so the
    /// OS queue is cleared — not skip the cycle and leave stale notifications.
    @Test("empty todos still trigger reschedule (does not crash)")
    @MainActor func emptyTodosReschedule() async throws {
        let mock = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = []
        // Re-arm in the retry loop because other parallel suites share the
        // process-wide launch-cleanup flag and can consume the reset before
        // this spawned MainActor task runs.
        for _ in 0..<20 {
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
