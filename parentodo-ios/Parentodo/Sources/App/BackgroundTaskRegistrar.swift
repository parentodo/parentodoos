import Foundation
import BackgroundTasks
import OSLog
import UserNotifications

/// What the refresh handler needs from a `BGAppRefreshTask`, so tests can drive the handler with a fake.
protocol RefreshTaskHandle: AnyObject, Sendable {
    func setTaskCompleted(success: Bool)
    func setExpirationHandler(_ handler: @escaping @Sendable () -> Void)
}

/// The system task behind `RefreshTaskHandle`. BGTaskScheduler hands the task to the handler on a
/// background queue; the handler only completes it and sets its expiration handler, which the
/// system allows from any thread.
private final class AppRefreshTaskHandle: RefreshTaskHandle, @unchecked Sendable {
    private let task: BGAppRefreshTask

    init(_ task: BGAppRefreshTask) {
        self.task = task
    }

    func setTaskCompleted(success: Bool) {
        task.setTaskCompleted(success: success)
    }

    func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {
        task.expirationHandler = handler
    }
}

/// Registers and manages the BGAppRefreshTask for the 2-track reminder system.
///
/// - AC10: Registers "com.parentodo.reminderRefill" with BGTaskScheduler.
///   The handler runs one RescheduleCoordinator pass for promotion checks and slot refill once the
///   session is ready. Budget awareness: 30-second execution limit.
enum BackgroundTaskRegistrar {

    static let taskIdentifier = "com.parentodo.reminderRefill"
    /// How long the handler waits for the session to become ready before it gives up without a pass.
    static let readinessDeadline: Duration = .seconds(20)
    private static let logger = Logger(subsystem: "com.parentodo.app", category: "BackgroundTaskRegistrar")

    /// Register the background refresh task.
    /// Call once from `ParentodoApp.init()` before the app finishes launching.
    ///
    /// - Parameter coordinator: The shared RescheduleCoordinator instance.
    static func register(coordinator: RescheduleCoordinator) {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else { return }
            // BGTaskScheduler calls this on a background thread — dispatch to MainActor.
            let handle = AppRefreshTaskHandle(refreshTask)
            Task { @MainActor in
                Self.handleRefresh(task: handle, coordinator: coordinator)
            }
        }
        logger.debug("Registered BGAppRefreshTask: \(taskIdentifier)")
    }

    /// Registers the handler and submits the first request. Call once, from `ParentodoApp.init()`.
    @MainActor
    static func start(coordinator: RescheduleCoordinator) {
        register(coordinator: coordinator)
        scheduleNext()
        #if DEBUG
        observeDebugTrigger(coordinator: coordinator)
        #endif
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

    /// Submits the next request first (Apple's recommendation), then runs one pass once the session is
    /// ready and completes the task when that pass has ended: true after a pass, false when the session
    /// was not ready by the deadline or the task expired first. Expiration only cancels the wait; the
    /// work completes the task, so it completes exactly once. Returns the work, for tests.
    @MainActor
    @discardableResult
    static func handleRefresh(
        task: any RefreshTaskHandle,
        coordinator: RescheduleCoordinator,
        readinessDeadline: Duration = Self.readinessDeadline,
        submit: () -> Void = Self.scheduleNext
    ) -> Task<Void, Never> {
        submit()
        let work = Task { @MainActor in
            let ran = await coordinator.rescheduleWhenReady(deadline: readinessDeadline)
            task.setTaskCompleted(success: ran)
            logger.debug("BGAppRefreshTask completed, pass ran: \(ran)")
            #if DEBUG
            let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
            let pending = requests.map(\.identifier).sorted()
            logger.debug("pending after the refresh: \(pending, privacy: .public)")
            #endif
        }
        task.setExpirationHandler { work.cancel() }
        return work
    }
}

#if DEBUG
extension BackgroundTaskRegistrar {
    /// DEBUG only. The simulator answers `submit` with `BGTaskScheduler.Error.unavailable`, so the simulator
    /// check runs the handler through this Darwin notification (`notifyutil -p`) with a task that only logs.
    static let debugTriggerName = "com.parentodo.debug.reminderRefill"
    @MainActor private static var debugCoordinator: RescheduleCoordinator?

    @MainActor
    static func observeDebugTrigger(coordinator: RescheduleCoordinator) {
        debugCoordinator = coordinator
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            debugRefreshTriggerFired,
            debugTriggerName as CFString,
            nil,
            .deliverImmediately
        )
    }

    @MainActor
    fileprivate static func fireDebugTrigger() {
        guard let coordinator = debugCoordinator else { return }
        logger.debug("debug refresh trigger")
        handleRefresh(task: LoggingRefreshTask(), coordinator: coordinator)
    }
}

private func debugRefreshTriggerFired(
    _: CFNotificationCenter?,
    _: UnsafeMutableRawPointer?,
    _: CFNotificationName?,
    _: UnsafeRawPointer?,
    _: CFDictionary?
) {
    Task { @MainActor in BackgroundTaskRegistrar.fireDebugTrigger() }
}

private final class LoggingRefreshTask: RefreshTaskHandle, Sendable {
    private let logger = Logger(subsystem: "com.parentodo.app", category: "BackgroundTaskRegistrar")

    func setTaskCompleted(success: Bool) {
        logger.debug("debug refresh task completed, success: \(success)")
    }

    func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {}
}
#endif
