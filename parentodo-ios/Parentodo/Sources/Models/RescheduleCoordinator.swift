import Foundation
import UserNotifications

/// Coordinates notification rescheduling across the 2-track reminder system.
///
/// - AC16: Debounced reschedule — called from `FamilyDataStore.todos.didSet`.
///   Cancels any pending reschedule task and starts a new 2-second countdown.
/// - AC17: Foreground reschedule — called from `MainTabView.onChange(of: scenePhase)`
///   and on `NSSystemClockDidChange` notifications.
/// - AC11: Permission request — called at first guide activation.
@Observable @MainActor
final class RescheduleCoordinator {

    // MARK: - State

    /// Whether the user has been shown the permission prompt.
    private(set) var permissionDenied = false

    // MARK: - Private

    private var debounceTask: Task<Void, Never>?
    private let notificationCenter: NotificationScheduling

    // MARK: - Init

    init(notificationCenter: NotificationScheduling = UNUserNotificationCenter.current()) {
        self.notificationCenter = notificationCenter
    }

    // MARK: - AC16: Debounced Reschedule

    /// Schedule a notification reschedule after a 2-second debounce.
    /// Call this from `FamilyDataStore.todos` didSet.
    func schedulePendingReschedule() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return  // Task cancelled — a newer call will take over
            }
            guard let self, !Task.isCancelled else { return }
            await self.performReschedule()
        }
    }

    // MARK: - AC17: Foreground Reschedule

    /// Immediately reschedule without debounce.
    /// Call from `MainTabView.onChange(of: scenePhase)` when entering foreground,
    /// and when `NSNotification.Name.NSSystemClockDidChange` fires.
    func rescheduleOnForeground() {
        // Cancel any pending debounced reschedule — foreground takes priority
        debounceTask?.cancel()
        debounceTask = nil
        Task { [weak self] in
            await self?.performReschedule()
        }
    }

    // MARK: - AC11: Permission Request

    /// Request notification authorization if not already determined.
    /// Sets `permissionDenied` so callers can show in-app cards as a fallback.
    ///
    /// - Parameter notificationCenter: Injected for testability; defaults to live center.
    func requestPermissionIfNeeded() async {
        let settings = await notificationCenter.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else {
            if settings.authorizationStatus == .denied {
                permissionDenied = true
            }
            return
        }

        do {
            let granted = try await notificationCenter.requestAuthorization(
                options: [.alert, .sound, .badge]
            )
            permissionDenied = !granted
        } catch {
            permissionDenied = true
        }
    }

    // MARK: - Private

    private func performReschedule() async {
        // Reschedule logic will be expanded in later ACs (Track 1 slot fill, Track 2 briefing).
        // This hook point is intentionally minimal — it will be filled by the scheduling engine.
    }
}
