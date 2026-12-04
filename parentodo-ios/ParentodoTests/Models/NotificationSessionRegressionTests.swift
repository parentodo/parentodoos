import Foundation
import Testing
@testable import Parentodo

private actor NotificationAuditAddGate {
    private var started = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?

    func suspendFirstAdd() async {
        guard !started else { return }
        started = true
        waiter?.resume()
        waiter = nil
        await withCheckedContinuation { release = $0 }
    }

    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func resume() {
        release?.resume()
        release = nil
    }
}

private final class NotificationAuditCenter: NotificationScheduling, @unchecked Sendable {
    let gate: NotificationAuditAddGate?
    private let lock = NSLock()
    private var storage: [NotificationSchedulingRequest] = []
    private var failNext = false
    private var deliveredCleared = false

    init(gate: NotificationAuditAddGate? = nil) { self.gate = gate }

    var requests: [NotificationSchedulingRequest] { lock.withLock { storage } }
    var removedDelivered: Bool { lock.withLock { deliveredCleared } }
    func failNextAdd() { lock.withLock { failNext = true } }

    func addNotification(_ request: NotificationSchedulingRequest) async throws {
        if let gate { await gate.suspendFirstAdd() }
        try lock.withLock {
            if failNext {
                failNext = false
                throw NSError(domain: "NotificationAudit", code: 1)
            }
            storage.removeAll { $0.identifier == request.identifier }
            storage.append(request)
        }
    }

    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        lock.withLock { storage.removeAll { identifiers.contains($0.identifier) } }
    }
    func removeAllPendingNotifications() { lock.withLock { storage.removeAll() } }
    func removeAllDeliveredNotifications() { lock.withLock { deliveredCleared = true } }
    func pendingNotificationCount() async -> Int { requests.count }
    func requestAuthorization() async throws -> Bool { true }
    func isAuthorized() async -> Bool { true }
    func registerCategories(_ categories: [[String: Any]]) {}
}

extension FuzzyNotificationVerificationTests {
    private func notificationSessionTodo() -> Todo {
        let now = Date()
        let end = Calendar.current.date(byAdding: .day, value: 30, to: now)!
        return Todo(
            id: "session-habit", guideId: "guide", title: "Session habit", sortOrder: 0,
            windowStart: NotificationCivilDate.key(for: now, timeZone: .current),
            windowEnd: NotificationCivilDate.key(for: end, timeZone: .current),
            precision: .month, dueAt: nil, memo: nil, status: .pending,
            completedAt: nil, taskType: .dailyRecurringHabit, createdAt: nil
        )
    }

    @Test("Session reset removes pending and delivered notifications even during an OS add", ProcessWideStateSerialized())
    func resetDuringSuspendedAdd() async throws {
        let gate = NotificationAuditAddGate()
        let center = NotificationAuditCenter(gate: gate)
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        let session = NotificationSession(userId: "A", familyId: "familyA", generation: 1)
        coordinator.activateSession(session)
        defer { coordinator.resetSession(signedOut: false) }
        coordinator.todos = [notificationSessionTodo()]
        let reschedule = Task { await coordinator.performReschedule() }
        await gate.waitUntilStarted()
        coordinator.resetSession(signedOut: false)
        #expect(center.requests.isEmpty)
        #expect(center.removedDelivered)
        await gate.resume()
        await reschedule.value
        #expect(center.requests.isEmpty)
        #expect(RescheduleCoordinator.scheduledIdentifiers.isEmpty)
        let generation = coordinator.rescheduleGeneration
        coordinator.rescheduleOnForeground()
        try await coordinator.waitForRescheduleForTesting(after: generation)
        #expect(center.requests.isEmpty)
    }

    @Test("A new family's same identifier survives stale-add cleanup", ProcessWideStateSerialized())
    func newFamilyWaitsForOldAdd() async {
        let gate = NotificationAuditAddGate()
        let center = NotificationAuditCenter(gate: gate)
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        let old = NotificationSession(userId: "A", familyId: "familyA", generation: 1)
        coordinator.activateSession(old)
        defer { coordinator.resetSession(signedOut: false) }
        coordinator.todos = [notificationSessionTodo()]
        let first = Task { await coordinator.performReschedule() }
        await gate.waitUntilStarted()
        let next = NotificationSession(userId: "B", familyId: "familyB", generation: 2)
        coordinator.activateSession(next)
        await coordinator.loadBriefingConfig(familyId: next.familyId, repository: MockTodoRepository())
        coordinator.updateSnapshot(todos: [notificationSessionTodo()], members: [], for: next)
        let second = Task { await coordinator.performReschedule() }
        await gate.resume()
        await first.value
        await second.value
        #expect(!center.requests.isEmpty)
        #expect(center.requests.allSatisfy { $0.userInfo["familyId"] == next.familyId })
        #expect(RescheduleCoordinator.scheduledIdentifiers.contains("session-habit_initial_daily"))
    }

    @Test("Snapshots wait for config readiness and reject the wrong session", ProcessWideStateSerialized())
    func snapshotReadiness() async {
        let center = NotificationAuditCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        let session = NotificationSession(userId: "A", familyId: "familyA", generation: 1)
        coordinator.activateSession(session)
        defer { coordinator.resetSession(signedOut: false) }
        coordinator.updateSnapshot(todos: [notificationSessionTodo()], members: [], for: session)
        #expect(coordinator.todos.isEmpty)
        await coordinator.loadBriefingConfig(familyId: session.familyId, repository: MockTodoRepository())
        #expect(coordinator.isReady(for: session))
        coordinator.updateSnapshot(todos: [notificationSessionTodo()], members: [], for: session)
        #expect(coordinator.todos.count == 1)
        coordinator.activateSession(NotificationSession(userId: "B", familyId: "familyB", generation: 2))
        coordinator.updateSnapshot(todos: [notificationSessionTodo()], members: [], for: session)
        #expect(coordinator.todos.isEmpty)
        #expect(!coordinator.isReady(for: session))
    }

    @Test("Failed add is retried instead of being cached as successful", ProcessWideStateSerialized())
    func failedAddRetries() async {
        let center = NotificationAuditCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        coordinator.resetSession(signedOut: false)
        defer { coordinator.resetSession(signedOut: false) }
        coordinator.todos = [notificationSessionTodo()]
        center.failNextAdd()
        await coordinator.performReschedule()
        #expect(!RescheduleCoordinator.scheduledIdentifiers.contains("session-habit_initial_daily"))
        await coordinator.performReschedule()
        #expect(RescheduleCoordinator.scheduledIdentifiers.contains("session-habit_initial_daily"))
        #expect(center.requests.contains { $0.identifier == "session-habit_initial_daily" })
    }
}
