import Testing
import Foundation
@testable import Parentodo

/// Regression: `RescheduleCoordinator.hasPerformedLaunchCleanup` guards a
/// one-time wipe of the OS pending-notifications queue. When multiple
/// coordinator instances exist in the same process (observed in production as
/// 77+ "launch cleanup" events in one log file, with bursts of 12 at a time —
/// matching the number of todos in a Firestore batch shift), every new
/// instance re-runs the wipe and destroys the pending notifications the
/// previous instance just scheduled. Net user-visible symptom: "Guide 할당 후
/// pending notifications 빈 목록" (empty after assignment/shift).
///
/// Fix invariant: the launch cleanup must be **process-wide**, not per-instance.
/// Regardless of how many `RescheduleCoordinator` instances live in a single
/// process, `removeAllPendingNotifications()` must fire at most once.
@Suite("RescheduleCoordinator identity churn (process-wide cleanup invariant)", .serialized)
struct RescheduleCoordinatorIdentityChurnTests {

    @Test("Second coordinator instance in same process must not re-wipe the OS queue")
    @MainActor
    func secondCoordinatorDoesNotWipe() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let todos = Self.makeTodayTodos()

        // Instance A: first after reset — performs legitimate launch cleanup + schedule.
        // (We don't assert A.allRemoved because cross-suite parallel tests may have
        // flipped the process-wide flag between our reset and A's first performReschedule.
        // The core invariant we care about is B, below.)
        let coordA = RescheduleCoordinator(notificationCenter: mock)
        coordA.todos = todos
        coordA.rescheduleOnForeground()
        try await Task.sleep(for: .milliseconds(400))

        let addedAfterA = mock.addedIdentifiers.count
        #expect(addedAfterA > 0, "A should schedule ≥1 briefing for today todos, got \(addedAfterA)")

        // Reset spy flag so we can detect a SECOND wipe.
        mock.allRemoved = false

        // Instance B: new coordinator in SAME process (simulates observed churn).
        let coordB = RescheduleCoordinator(notificationCenter: mock)
        coordB.todos = todos
        coordB.rescheduleOnForeground()
        try await Task.sleep(for: .milliseconds(400))

        #expect(!mock.allRemoved,
                "Second coordinator instance wiped the OS queue — launch cleanup is not process-wide")
        #expect(!mock.addedIdentifiers.isEmpty,
                "After churn, pending should be non-empty, got \(mock.addedIdentifiers)")
    }

    @Test("Third and subsequent coordinators keep pending set stable (no wipe cascade)")
    @MainActor
    func cascadingChurnPreservesPending() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let mock = MockNotificationCenter()
        let todos = Self.makeTodayTodos()

        // 5 coordinator instances — mirrors production log where 12 "launch cleanup"
        // events fired in the same second during a single Firestore batch shift.
        var identifiersPerRound: [Int] = []
        for _ in 0 ..< 5 {
            let coord = RescheduleCoordinator(notificationCenter: mock)
            coord.todos = todos
            coord.rescheduleOnForeground()
            try await Task.sleep(for: .milliseconds(300))
            identifiersPerRound.append(mock.addedIdentifiers.count)
        }

        // Invariant: final pending must still be ≥1. Any "wipe + don't re-add"
        // cascade would leave the queue empty.
        #expect(mock.addedIdentifiers.count >= 1,
                "After 5 coordinator churn, pending=\(mock.addedIdentifiers.count), history=\(identifiersPerRound)")
    }

    // MARK: - Helpers

    private static func makeTodayTodos() -> [Todo] {
        let today = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        let startStr = formatter.string(from: today)
        let endStr = formatter.string(from: Calendar.current.date(byAdding: .day, value: 3, to: today)!)

        return [
            Todo(
                id: "todo-churn-1",
                guideId: "g",
                guideItemId: "gi-1",
                title: "Test Today Briefing",
                assignedMemberId: "m-1",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(),
                    windowDuration: .components(DateComponents(day: 3))
                ),
                userDeltaDays: 0,
                sortOrder: 1,
                windowStart: startStr,
                windowEnd: endStr,
                precision: .day,
                dueAt: nil,
                memo: nil,
                status: .open,
                completedAt: nil,
                taskType: .annualCalendarEvent,
                createdAt: nil
            )
        ]
    }
}
