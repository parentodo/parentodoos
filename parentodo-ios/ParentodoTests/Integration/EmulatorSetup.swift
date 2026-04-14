import Foundation
import FirebaseCore
import FirebaseFirestore
import FirebaseAuth
import Testing

/// Connection constants for the Firebase Emulator suite.
private enum EmulatorConstants {
    static let host = "127.0.0.1"
    static let firestorePort = 8080
    static let authPort = 9099
    static let projectId = "parentodo-4e4c6"
}

/// Shared helper that configures Firebase to talk to the local emulator suite.
/// Call `EmulatorSetup.configure()` once per process; it is idempotent.
@MainActor
enum EmulatorSetup {

    private(set) static var isConfigured = false

    /// Lazy one-time registration of the process-level shutdown observer.
    /// Accessing this property has the side effect of registering
    /// `FirestoreShutdownObserver` with `XCTestObservationCenter`, ensuring
    /// Firestore is terminated and the test process exits cleanly — even if
    /// a listener was leaked. The bootstrap runs exactly once per test bundle
    /// because static lets are dispatch_once in Swift.
    private static let _observerBootstrap: Void = {
        FirestoreShutdownObserver.shared.register()
    }()

    /// Configure Firebase to use the local emulator. Safe to call multiple times.
    static func configure() {
        _ = _observerBootstrap  // ensure shutdown hook is registered before any listener is created
        guard !isConfigured else { return }

        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }

        Auth.auth().useEmulator(withHost: EmulatorConstants.host, port: EmulatorConstants.authPort)

        // Configure BOTH Firestore singletons — Firestore.firestore() and
        // Firestore.firestore(database:) are separate instances even for "(default)".
        for db in [Firestore.firestore(), Firestore.firestore(database: "(default)")] {
            let settings = db.settings
            settings.host = "\(EmulatorConstants.host):\(EmulatorConstants.firestorePort)"
            settings.cacheSettings = MemoryCacheSettings()
            settings.isSSLEnabled = false
            db.settings = settings
        }

        isConfigured = true
    }

    /// Delete all documents in the emulator Firestore (default database).
    nonisolated static func clearFirestore() async throws {
        let urlString = "http://\(EmulatorConstants.host):\(EmulatorConstants.firestorePort)"
            + "/emulator/v1/projects/\(EmulatorConstants.projectId)/databases/(default)/documents"
        guard let url = URL(string: urlString) else {
            throw EmulatorError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw EmulatorError.clearFailed
        }
    }

    /// Clear all Auth emulator accounts.
    nonisolated static func clearAuth() async throws {
        let urlString = "http://\(EmulatorConstants.host):\(EmulatorConstants.authPort)"
            + "/emulator/v1/projects/\(EmulatorConstants.projectId)/accounts"
        guard let url = URL(string: urlString) else {
            throw EmulatorError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw EmulatorError.clearFailed
        }
    }

    /// Tear down the Firestore singletons used by the integration test host so
    /// the process can exit cleanly. Called by `FirestoreShutdownObserver`
    /// at `testBundleDidFinish`, but also exposed as an explicit async API so
    /// individual test helpers (or ad-hoc debugging) can drive the shutdown.
    ///
    /// Order matters: `disableNetwork()` is called FIRST to stop the live
    /// write-stream retry loop (Firestore SDK keeps retrying failed writes,
    /// which holds the gRPC channel alive and produces `too_many_pings` GOAWAY
    /// errors during shutdown). `terminate()` then closes the client — but
    /// note: `terminate()` alone does NOT cancel pending writes, so without
    /// disableNetwork first the retry loop can outlive the call.
    ///
    /// Terminates BOTH Firestore singletons — the bare `Firestore.firestore()`
    /// and the named/"(default)" instance are distinct objects in the SDK.
    /// Errors are swallowed — if the channel is already closed or Firestore
    /// was never configured in this process, that's fine.
    nonisolated static func shutdown() async {
        for db in [Firestore.firestore(), Firestore.firestore(database: "(default)")] {
            try? await db.disableNetwork()
            try? await db.terminate()
        }
    }

    /// Check whether the Firestore emulator is reachable. Used to skip tests
    /// when the emulator suite is not running.
    nonisolated static func isEmulatorReachable() async -> Bool {
        let urlString = "http://\(EmulatorConstants.host):\(EmulatorConstants.firestorePort)/"
        guard let url = URL(string: urlString) else { return false }
        do {
            let (_, response) = try await URLSession.shared.data(from: url)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    enum EmulatorError: Error, CustomStringConvertible {
        case invalidURL
        case clearFailed

        var description: String {
            switch self {
            case .invalidURL: return "Invalid emulator URL"
            case .clearFailed: return "Failed to clear emulator data"
            }
        }
    }
}

/// Custom test tag for integration tests that require the Firebase emulator.
extension Tag {
    @Tag static var integration: Self
}
