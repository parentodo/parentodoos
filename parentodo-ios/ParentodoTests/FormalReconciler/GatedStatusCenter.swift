import Foundation
@testable import Parentodo

/// Notification center double whose first N `permissionStatus()` calls park until the
/// test releases them by arrival index. The pending queue replaces by identifier, as the OS does.
final class GatedStatusCenter: NotificationScheduling, NotificationPermissionStatusProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var currentStatus: NotificationPermissionStatus = .authorized
    private var holdsLeft = 0
    private var parked: [CheckedContinuation<Void, Never>?] = []
    private var storage: [String: NotificationSchedulingRequest] = [:]
    private var parkWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    var status: NotificationPermissionStatus {
        get { lock.withLock { currentStatus } }
        set { lock.withLock { currentStatus = newValue } }
    }

    /// Parks the next `count` status queries.
    func hold(_ count: Int) { lock.withLock { holdsLeft = count } }

    /// Status queries parked so far, released or not.
    var parkedCount: Int { lock.withLock { parked.count } }

    /// Returns once `count` status queries have parked.
    func waitUntilParked(_ count: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let reached: Bool = lock.withLock {
                guard parked.count < count else { return true }
                parkWaiters.append((count, continuation))
                return false
            }
            if reached { continuation.resume() }
        }
    }

    var pendingIdentifiers: [String] { lock.withLock { storage.keys.sorted() } }

    /// Resumes the status query that parked `index`-th (0-based).
    func release(_ index: Int) {
        let continuation: CheckedContinuation<Void, Never>? = lock.withLock {
            let parkedContinuation = parked[index]
            parked[index] = nil
            return parkedContinuation
        }
        continuation?.resume()
    }

    func permissionStatus() async -> NotificationPermissionStatus {
        let park: Bool = lock.withLock {
            guard holdsLeft > 0 else { return false }
            holdsLeft -= 1
            return true
        }
        if park {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let reached: [CheckedContinuation<Void, Never>] = lock.withLock {
                    parked.append(continuation)
                    let due = parkWaiters.filter { $0.count <= parked.count }.map(\.continuation)
                    parkWaiters.removeAll { $0.count <= parked.count }
                    return due
                }
                reached.forEach { $0.resume() }
            }
        }
        return status
    }

    func addNotification(_ request: NotificationSchedulingRequest) async throws {
        lock.withLock { storage[request.identifier] = request }
    }

    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        lock.withLock { for identifier in identifiers { storage[identifier] = nil } }
    }

    func removeAllPendingNotifications() { lock.withLock { storage.removeAll() } }
    func removeAllDeliveredNotifications() {}
    func pendingNotificationCount() async -> Int { lock.withLock { storage.count } }
    func requestAuthorization() async throws -> Bool { true }
    func isAuthorized() async -> Bool { status == .authorized }
    func registerCategories(_ categories: [[String: Any]]) {}
}
