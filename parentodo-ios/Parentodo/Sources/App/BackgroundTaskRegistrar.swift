import Foundation
import BackgroundTasks
import OSLog

/// Wraps a non-Sendable value for safe transfer across concurrency domains.
/// Use only when you are certain no concurrent access occurs.
private final class UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Registers and manages the BGAppRefreshTask for the 2-track reminder system.
///
/// - AC10: Registers "com.parentodo.reminderRefill" with BGTaskScheduler.
///   The handler calls the RescheduleCoordinator for promotion checks and slot refill.
///   Budget awareness: 30-second execution limit.
enum BackgroundTaskRegistrar {

    static let taskIdentifier = "com.parentodo.reminderRefill"
    private static let logger = Logger(subsystem: "com.parentodo.app", category: "BackgroundTaskRegistrar")

    /// Register the background refresh task.
    /// Call once from `ParentodoApp.init()` before the first scene connection.
    ///
    /// - Parameter coordinator: The shared RescheduleCoordinator instance.
    static func register(coordinator: RescheduleCoordinator) {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else { return }
            // BGTaskScheduler calls this on a background thread — dispatch to MainActor.
            // BGAppRefreshTask is not Sendable; wrap to cross the actor boundary safely.
            let box = UncheckedSendableBox(refreshTask)
            Task { @MainActor in
                Self.handleRefresh(task: box.value, coordinator: coordinator)
            }
        }
        logger.debug("Registered BGAppRefreshTask: \(taskIdentifier)")
    }

    /// Schedule the next background refresh execution.
    /// Call after each task completion and at app launch.
    static func scheduleNext() {
        let request = makeRefreshRequest()

        do {
            try BGTaskScheduler.shared.submit(request)
            logger.debug("Scheduled next BGAppRefreshTask")
        } catch {
            logger.error("Failed to schedule BGAppRefreshTask: \(error)")
        }
    }

    /// Creates a scheduler request without submitting it, so tests can verify
    /// the app's refresh policy without touching the process-wide scheduler.
    static func makeRefreshRequest(now: Date = Date()) -> BGAppRefreshTaskRequest {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        // Earliest begin date: 15 minutes from now to avoid hammering
        request.earliestBeginDate = now.addingTimeInterval(15 * 60)
        return request
    }

    // MARK: - Private

    @MainActor
    private static func handleRefresh(task: BGAppRefreshTask, coordinator: RescheduleCoordinator) {
        // 30-second budget — schedule next before doing work (Apple recommendation)
        scheduleNext()

        // Box task for use in the expiration handler closure (which runs nonisolated).
        let taskBox = UncheckedSendableBox(task)

        let workTask = Task { @MainActor in
            coordinator.rescheduleOnForeground()
            taskBox.value.setTaskCompleted(success: true)
            logger.debug("BGAppRefreshTask completed successfully")
        }

        task.expirationHandler = {
            workTask.cancel()
            taskBox.value.setTaskCompleted(success: false)
        }
    }
}
