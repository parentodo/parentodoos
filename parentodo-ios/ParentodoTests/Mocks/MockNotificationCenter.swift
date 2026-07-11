import Foundation
@testable import Parentodo

/// Mock implementation of NotificationScheduling for unit tests.
/// Single-threaded test use only.
final class MockNotificationCenter: NotificationScheduling, @unchecked Sendable {

    // Spy state
    var addedIdentifiers: [String] = []
    var addedBodies: [String: String] = [:]
    var addHistory: [String] = []
    var removedIdentifiers: [String] = []
    var allRemoved = false
    var authorizationRequested = false
    var categoriesRegistered = false

    // Stubbable
    var stubbedAuthResult = true
    var stubbedIsAuthorized = true
    var addShouldThrow: Error?

    /// Signals once per mutation (add / remove / removeAll). Tests that trigger
    /// a fire-and-forget async operation on the scheduler (e.g.
    /// `rescheduleOnForeground()`) can wait for this instead of a fixed
    /// `Task.sleep(...)` to avoid flakiness from timing assumptions.
    private let mutationSignal = DispatchSemaphore(value: 0)

    // swiftlint:disable:next function_parameter_count
    func addNotification(
        identifier: String,
        title: String,
        body: String,
        triggerDateComponents: DateComponents,
        repeats: Bool,
        categoryIdentifier: String,
        userInfo: [String: String],
        interruptionLevel: Int
    ) async throws {
        if let error = addShouldThrow { throw error }
        addedIdentifiers.append(identifier)
        addHistory.append(identifier)
        addedBodies[identifier] = body
        mutationSignal.signal()
    }

    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        removedIdentifiers.append(contentsOf: identifiers)
        addedIdentifiers.removeAll { identifiers.contains($0) }
        mutationSignal.signal()
    }

    func removeAllPendingNotifications() {
        allRemoved = true
        addedIdentifiers.removeAll()
        mutationSignal.signal()
    }

    func pendingNotificationCount() async -> Int {
        addedIdentifiers.count
    }

    func requestAuthorization() async throws -> Bool {
        authorizationRequested = true
        return stubbedAuthResult
    }

    func isAuthorized() async -> Bool {
        stubbedIsAuthorized
    }

    func registerCategories(_ categories: [[String: Any]]) {
        categoriesRegistered = true
    }

    // Test helpers
    func reset() {
        addedIdentifiers.removeAll()
        addHistory.removeAll()
        removedIdentifiers.removeAll()
        addedBodies.removeAll()
        allRemoved = false
        authorizationRequested = false
        categoriesRegistered = false
        drainMutationSignals()
    }

    var pendingCount: Int { addedIdentifiers.count }

    // MARK: - Semaphore-based waiters

    /// Consume any queued mutation signals. Call before triggering an async
    /// operation so the subsequent `waitForQuiescence` measures only the new
    /// operation's output, not stale signals from prior activity.
    func drainMutationSignals() {
        while mutationSignal.wait(timeout: .now()) == .success { /* drain */ }
    }

    /// Block until the scheduler has been silent for `quietMs` milliseconds,
    /// or until `timeout` seconds elapse. Returns true on clean quiescence,
    /// false on timeout.
    ///
    /// Usage pattern (after calling a fire-and-forget async operation):
    ///   mock.drainMutationSignals()
    ///   coordinator.rescheduleOnForeground()
    ///   #expect(mock.waitForQuiescence())
    ///   // now mock.addedIdentifiers / removedIdentifiers reflect all work
    ///
    /// Why not poll `addedIdentifiers.count`? That's still a timing assumption
    /// (how long between polls?). The semaphore signals the instant a mutation
    /// happens, and quiescence is the absence-of-signal for `quietMs` ms.
    func waitForQuiescence(quietMs: Int = 200, timeout: TimeInterval = 5) -> Bool {
        let deadline = DispatchTime.now() + timeout
        while DispatchTime.now() < deadline {
            if mutationSignal.wait(timeout: .now() + .milliseconds(quietMs)) == .timedOut {
                return true  // no mutation for quietMs → scheduler is idle
            }
            // A mutation arrived — reset the quiet window and keep waiting.
        }
        return false  // deadline exceeded without observing quiescence
    }
}
