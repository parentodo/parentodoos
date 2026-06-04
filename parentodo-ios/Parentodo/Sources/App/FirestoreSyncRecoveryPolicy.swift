import FirebaseFirestore
import Foundation
import Network

/// App-level recovery nudge for the integration-test requirement that online
/// recovery starts within 2–5 seconds while preserving Firestore's queued write
/// order. Firestore owns the durable queue/order; this policy only schedules a
/// bounded `enableNetwork()` nudge after foreground/network recovery signals.
enum FirestoreSyncRecoveryPolicy {
    static let recoveryDelay: TimeInterval = 2
    static let maximumExpectedStartDelay: TimeInterval = 5

    static func startsWithinScenarioWindow(delay: TimeInterval = recoveryDelay) -> Bool {
        delay >= 2 && delay <= maximumExpectedStartDelay
    }

    @MainActor
    static func scheduleRecoverySync(databases: [Firestore]? = nil) {
        let delay = recoveryDelay
        let targetDatabases = databases ?? activeDatabases()
        Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            for db in targetDatabases {
                try? await db.enableNetwork()
            }
        }
    }

    @MainActor
    static func activeDatabases() -> [Firestore] {
        if UserRepository.useEmulators {
            return [Firestore.firestore(), Firestore.firestore(database: "(default)")]
        }
        return [Firestore.firestore(), Firestore.firestore(database: UserRepository.databaseName)]
    }
}

@MainActor
final class FirestoreNetworkRecoveryMonitor {
    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "parentodo.firestore-network-recovery")
    private var wasUnsatisfied = false
    private var isStarted = false

    init(monitor: NWPathMonitor = NWPathMonitor()) {
        self.monitor = monitor
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.handle(path.status)
            }
        }
        monitor.start(queue: queue)
    }

    func cancel() {
        monitor.cancel()
    }

    private func handle(_ status: NWPath.Status) {
        switch status {
        case .unsatisfied, .requiresConnection:
            wasUnsatisfied = true
        case .satisfied:
            if wasUnsatisfied {
                FirestoreSyncRecoveryPolicy.scheduleRecoverySync()
            }
            wasUnsatisfied = false
        @unknown default:
            break
        }
    }
}
