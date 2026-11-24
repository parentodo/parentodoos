import Foundation
@testable import Parentodo

/// Seam S1 of the formal-scheduler replay: a notification center whose permission queries and adds park
/// as gates until the driver releases them. With gating off it answers at once (the concretizer
/// self-check). The pending queue replaces a request with the same identifier, as the OS does.
/// The two awaited calls are MainActor-isolated, like the coordinator, so a released call resumes on the
/// MainActor queue: after one Task.yield the driver knows the pass ran to its next await.
final class GatedNotificationCenter: NotificationScheduling, NotificationPermissionStatusProviding, @unchecked Sendable {
    enum GateKind: Hashable, CustomStringConvertible {
        case permission
        case add(identifier: String)

        var description: String {
            switch self {
            case .permission: "permission"
            case .add(let identifier): "add \(identifier)"
            }
        }
    }

    struct Gate: Hashable {
        let sequence: Int
        let kind: GateKind
    }

    struct AddRefused: Error {}

    private let lock = NSLock()
    private var gating: Bool
    private var currentStatus: NotificationPermissionStatus = .authorized
    private var lastSequence = 0
    private var parked: [Int: (kind: GateKind, continuation: CheckedContinuation<Outcome, Never>)] = [:]

    /// What a released gate hands back: the status at release time for a permission query (the model's
    /// PermReturn reads perm when it happens), or whether an add succeeds.
    private enum Outcome {
        case status(NotificationPermissionStatus)
        case added(Bool)
    }
    private var storage: [String: NotificationSchedulingRequest] = [:]

    init(gating: Bool) {
        self.gating = gating
    }

    /// A new process's center over the same OS queue (a relaunch): the pending requests and the permission stay.
    init(gating: Bool, keepingQueueOf previous: GatedNotificationCenter) {
        self.gating = gating
        let (queue, status) = previous.lock.withLock { (previous.storage, previous.currentStatus) }
        storage = queue
        currentStatus = status
    }

    var status: NotificationPermissionStatus {
        get { lock.withLock { currentStatus } }
        set { lock.withLock { currentStatus = newValue } }
    }

    /// Parked gates in arrival order.
    var gates: [Gate] {
        lock.withLock {
            parked.map { Gate(sequence: $0.key, kind: $0.value.kind) }.sorted { $0.sequence < $1.sequence }
        }
    }

    var pendingRequests: [NotificationSchedulingRequest] {
        lock.withLock { Array(storage.values) }
    }

    /// Resumes one parked gate. A permission query returns the status at this moment; an add released
    /// with ok == false throws from addNotification.
    @discardableResult
    func release(_ gate: Gate, ok: Bool = true) -> Bool {
        let resumed: (CheckedContinuation<Outcome, Never>, Outcome)? = lock.withLock {
            guard let entry = parked.removeValue(forKey: gate.sequence) else { return nil }
            switch entry.kind {
            case .permission: return (entry.continuation, .status(currentStatus))
            case .add: return (entry.continuation, .added(ok))
            }
        }
        resumed.map { $0.0.resume(returning: $0.1) }
        return resumed != nil
    }

    /// Stops gating and resumes every parked gate, so no pass stays suspended after a test.
    func releaseAll() {
        let resumed: [(CheckedContinuation<Outcome, Never>, Outcome)] = lock.withLock {
            gating = false
            let all = parked.values.map { entry -> (CheckedContinuation<Outcome, Never>, Outcome) in
                switch entry.kind {
                case .permission: (entry.continuation, .status(currentStatus))
                case .add: (entry.continuation, .added(true))
                }
            }
            parked.removeAll()
            return all
        }
        resumed.forEach { $0.0.resume(returning: $0.1) }
    }

    @MainActor
    private func park(_ kind: GateKind) async -> Outcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            let immediate: Outcome? = lock.withLock {
                guard gating else {
                    if case .permission = kind { return .status(currentStatus) }
                    return .added(true)
                }
                lastSequence += 1
                parked[lastSequence] = (kind, continuation)
                return nil
            }
            if let immediate { continuation.resume(returning: immediate) }
        }
    }

    @MainActor
    func permissionStatus() async -> NotificationPermissionStatus {
        guard case .status(let status) = await park(.permission) else { return status }
        return status
    }

    @MainActor
    func addNotification(_ request: NotificationSchedulingRequest) async throws {
        guard case .added(true) = await park(.add(identifier: request.identifier)) else { throw AddRefused() }
        lock.withLock { storage[request.identifier] = request }
    }

    func removePendingNotifications(withIdentifiers identifiers: [String]) {
        lock.withLock { for identifier in identifiers { storage[identifier] = nil } }
    }

    func removeAllPendingNotifications() { lock.withLock { storage.removeAll() } }
    func removeAllDeliveredNotifications() {}
    func pendingNotificationCount() async -> Int { lock.withLock { storage.count } }
    func requestAuthorization() async throws -> Bool { status == .authorized }
    func isAuthorized() async -> Bool { status == .authorized }
    func registerCategories(_ categories: [[String: Any]]) {}
}

/// The S3 debounce wait for the replay: it parks until fire() or until its task is cancelled, and a
/// cancellation (also one that lands before the wait parks) throws CancellationError, as Task.sleep does.
final class DebounceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var parked: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var cancelledEarly: Set<UUID> = []

    var isArmed: Bool { lock.withLock { !parked.isEmpty } }

    func wait(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let cancelled: Bool = lock.withLock {
                    if cancelledEarly.remove(id) != nil { return true }
                    parked[id] = continuation
                    return false
                }
                if cancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let continuation: CheckedContinuation<Void, Error>? = lock.withLock {
                if let continuation = parked.removeValue(forKey: id) { return continuation }
                cancelledEarly.insert(id)
                return nil
            }
            continuation?.resume(throwing: CancellationError())
        }
    }

    /// Ends the armed wait. False when no wait, or more than one, is parked.
    func fire() -> Bool {
        let continuation: CheckedContinuation<Void, Error>? = lock.withLock {
            guard parked.count == 1, let id = parked.keys.first else { return nil }
            return parked.removeValue(forKey: id)
        }
        continuation?.resume()
        return continuation != nil
    }
}
