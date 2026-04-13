import Foundation

/// Coordinates notification rescheduling across the 2-track reminder system.
///
/// Lives in App/ layer because it orchestrates platform-specific notification
/// scheduling through the NotificationScheduling protocol.
///
/// - AC16: Debounced reschedule — called from `FamilyDataStore.todos.didSet`.
/// - AC17: Foreground reschedule — called from `MainTabView.onChange(of: scenePhase)`.
/// - AC11: Permission request — called at first guide activation.
@Observable @MainActor
final class RescheduleCoordinator {

    // MARK: - State

    /// Whether the user denied notification permission (use in-app fallback).
    private(set) var permissionDenied = false

    // MARK: - Private

    private var debounceTask: Task<Void, Never>?
    private let notificationCenter: NotificationScheduling

    // MARK: - Init

    init(notificationCenter: NotificationScheduling) {
        self.notificationCenter = notificationCenter
    }

    // MARK: - AC16: Debounced Reschedule

    /// Schedule a notification reschedule after a 2-second debounce.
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
    func rescheduleOnForeground() {
        debounceTask?.cancel()
        debounceTask = nil
        Task { [weak self] in
            await self?.performReschedule()
        }
    }

    // MARK: - AC11: Permission Request

    /// Request notification authorization if not already determined.
    func requestPermissionIfNeeded() async {
        let authorized = await notificationCenter.isAuthorized()
        if authorized { return }

        do {
            let granted = try await notificationCenter.requestAuthorization()
            permissionDenied = !granted
        } catch {
            permissionDenied = true
        }
    }

    // MARK: - Private

    private func performReschedule() async {
        // TODO: Wire up Track 1 slot fill + Track 2 briefing scheduling engine
    }
}
