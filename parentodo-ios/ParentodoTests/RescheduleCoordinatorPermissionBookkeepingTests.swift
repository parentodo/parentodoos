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
        let center = PermissionStatusDouble()
        center.status = .denied
        let coordinator = makeCoordinator(center)

        try await awaitForegroundReschedule(coordinator)

        #expect(coordinator.permissionDenied)
        #expect(center.addHistory.isEmpty)
        #expect(RescheduleCoordinator.scheduledIdentifiers.isEmpty)

        center.status = .authorized
        try await awaitForegroundReschedule(coordinator)

        #expect(coordinator.permissionDenied == false)
        #expect(center.addHistory.contains("habit-perm-1_initial_daily"))
        #expect(RescheduleCoordinator.scheduledIdentifiers == Set(center.addedIdentifiers))
    }

    @Test("requestPermissionIfNeeded clears a stale refusal after the user grants",
          ProcessWideStateSerialized())
    @MainActor func grantClearsStaleRefusal() async {
        let center = PermissionStatusDouble()
        center.status = .denied
        let coordinator = makeCoordinator(center)
        await coordinator.requestPermissionIfNeeded()
        #expect(coordinator.permissionDenied)

        center.status = .authorized
        await coordinator.requestPermissionIfNeeded()
        #expect(coordinator.permissionDenied == false)
    }

    @Test("revocation drops existing claims and the next grant re-adds them",
          ProcessWideStateSerialized())
    @MainActor func revocationDropsClaims() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let center = PermissionStatusDouble()
        let coordinator = makeCoordinator(center)

        try await awaitForegroundReschedule(coordinator)
        #expect(RescheduleCoordinator.scheduledIdentifiers.contains("habit-perm-1_initial_daily"))
        let addsBeforeRevoke = center.addHistory.count

        center.status = .denied
        try await awaitForegroundReschedule(coordinator)

        #expect(coordinator.permissionDenied)
        #expect(RescheduleCoordinator.scheduledIdentifiers.isEmpty)
        #expect(center.addedIdentifiers.isEmpty)
        #expect(center.addHistory.count == addsBeforeRevoke)
        #expect(center.removedIdentifiers.contains("habit-perm-1_initial_daily"))

        center.status = .authorized
        try await awaitForegroundReschedule(coordinator)

        #expect(coordinator.permissionDenied == false)
        #expect(center.addHistory.count > addsBeforeRevoke)
        #expect(RescheduleCoordinator.scheduledIdentifiers.contains("habit-perm-1_initial_daily"))
    }

    @Test("a pass that started authorized cannot keep claims after a refusal",
          ProcessWideStateSerialized())
    @MainActor func refusalDuringInFlightAddDropsClaims() async throws {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        let center = PermissionStatusDouble()
        center.holdFirstAdd = true
        let coordinator = makeCoordinator(center)

        let generation = coordinator.rescheduleGeneration
        coordinator.rescheduleOnForeground()
        await center.waitUntilAddEnters()
        center.status = .denied
        center.releaseHeldAdd()
        try await coordinator.waitForRescheduleForTesting(after: generation)

        #expect(coordinator.permissionDenied)
        #expect(RescheduleCoordinator.scheduledIdentifiers.isEmpty)
        #expect(center.addedIdentifiers.isEmpty)
    }

    @MainActor
    private func makeCoordinator(_ center: PermissionStatusDouble) -> RescheduleCoordinator {
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        coordinator.todos = [coverageTodo(
            id: "habit-perm-1",
            title: "Brush teeth",
            taskType: .dailyRecurringHabit,
            windowStart: relativeDateString(-30),
            windowEnd: relativeDateString(365)
        )]
        coordinator.members = []
        return coordinator
    }
}

/// A NotificationScheduling double that reports the wrapper's tri-state status and can
/// hold an add open so a permission flip can land mid-reconciliation.
final class PermissionStatusDouble: NotificationScheduling, @unchecked Sendable {
    var status: NotificationPermissionStatus = .authorized
    var addedIdentifiers: [String] = []
    var addHistory: [String] = []
    var removedIdentifiers: [String] = []
    /// How many times the delivered notifications (the tray) were cleared.
    var deliveredClears = 0

    var holdFirstAdd = false
    private var releasedFirstAdd = false
    private let entered: AsyncStream<Void>
    private let enteredContinuation: AsyncStream<Void>.Continuation
    private let gate: AsyncStream<Void>
    private let gateContinuation: AsyncStream<Void>.Continuation

    init() {
        let enteredStream = AsyncStream<Void>.makeStream()
        entered = enteredStream.stream
        enteredContinuation = enteredStream.continuation
        let gateStream = AsyncStream<Void>.makeStream()
        gate = gateStream.stream
        gateContinuation = gateStream.continuation
    }

    func addNotification(_ request: NotificationSchedulingRequest) async throws {
        enteredContinuation.yield()
        if holdFirstAdd && !releasedFirstAdd {
            releasedFirstAdd = true
            for await _ in gate { break }
        }
        addedIdentifiers.append(request.identifier)
        addHistory.append(request.identifier)
    }

    func waitUntilAddEnters() async {
        for await _ in entered { break }
    }

    func releaseHeldAdd() {
        gateContinuation.finish()
    }

    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        removedIdentifiers.append(contentsOf: identifiers)
        addedIdentifiers.removeAll { identifiers.contains($0) }
    }

    func removeAllPendingNotifications() {
        addedIdentifiers.removeAll()
    }

    func removeAllDeliveredNotifications() {
        deliveredClears += 1
    }

    func pendingNotificationCount() async -> Int {
        addedIdentifiers.count
    }

    func requestAuthorization() async throws -> Bool {
        status == .authorized
    }

    func isAuthorized() async -> Bool {
        status == .authorized
    }

    func registerCategories(_ categories: [[String: Any]]) {}
}

extension PermissionStatusDouble: NotificationPermissionStatusProviding {
    func permissionStatus() async -> NotificationPermissionStatus { status }
}
