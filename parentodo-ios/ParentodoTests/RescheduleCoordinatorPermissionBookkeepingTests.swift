import Testing
import Foundation
@testable import Parentodo

/// Regression: the coordinator scheduled reminders regardless of the OS authorization,
/// so a parent who refused was still told reminders were set.
@Suite("RescheduleCoordinator — permission bookkeeping", .serialized)
struct RescheduleCoordinatorPermissionBookkeepingTests {
    @Test("denied permission is exposed and claims nothing, then a grant re-adds identifiers",
          ProcessWideStateSerialized())
    @MainActor func deniedThenGranted() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        mock.stubbedIsAuthorized = false
        mock.stubbedAuthResult = false
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        coordinator.todos = [coverageTodo(
            id: "habit-perm-1",
            title: "Brush teeth",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365)
        )]
        coordinator.members = []

        await coordinator.requestPermissionIfNeeded()
        #expect(coordinator.permissionDenied)
        try await awaitForegroundReschedule(coordinator)

        #expect(coordinator.permissionDenied)
        #expect(mock.addHistory.isEmpty)
        #expect(RescheduleCoordinator.scheduledIdentifiers.isEmpty)

        // The parent grants permission in Settings; the next foreground pass must recover.
        mock.stubbedIsAuthorized = true
        mock.stubbedAuthResult = true
        try await awaitForegroundReschedule(coordinator)

        #expect(coordinator.permissionDenied == false)
        #expect(mock.addHistory.contains("habit-perm-1_initial_daily"))
        #expect(RescheduleCoordinator.scheduledIdentifiers == Set(mock.addedIdentifiers))
    }

    @Test("requestPermissionIfNeeded clears a stale refusal after the user grants",
          ProcessWideStateSerialized())
    @MainActor func grantClearsStaleRefusal() async {
        let mock = MockNotificationCenter()
        mock.stubbedIsAuthorized = false
        mock.stubbedAuthResult = false
        let coordinator = RescheduleCoordinator(notificationCenter: mock)
        await coordinator.requestPermissionIfNeeded()
        #expect(coordinator.permissionDenied)

        mock.stubbedIsAuthorized = true
        await coordinator.requestPermissionIfNeeded()
        #expect(coordinator.permissionDenied == false)
    }
}
