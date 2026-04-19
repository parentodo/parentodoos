import XCTest

/// Minimal XCTestCase whose sole job is to keep `XCTestObservationCenter`
/// active for this bundle. Without at least one XCTestCase present in the
/// *running* test set, the XCTest observation infrastructure isn't initialized
/// for a Swift Testing–only bundle, and `testBundleDidFinish` never fires —
/// leaving `FirestoreShutdownObserver` silent and the process hung on gRPC
/// event loops that outlive `Firestore.terminate()`.
///
/// This class also performs the observer registration itself (via
/// `class func setUp()`), so the shutdown hook works regardless of whether
/// any Swift Testing suite happened to call `EmulatorSetup.configure()` first.
///
/// The class name ends in `Tests` so the integration-pass auto-discovery
/// (`scripts/local-build.sh`) routes it into the `-only-testing` filter for
/// Pass 2. The single test case is intentionally trivial.
final class IntegrationBundleFinalizerTests: XCTestCase {

    override class func setUp() {
        super.setUp()
        // Register the bundle-level shutdown hook. Idempotent — if another code
        // path (e.g. EmulatorSetup.configure) registered it earlier, adding
        // again is a no-op because XCTestObservationCenter deduplicates.
        FirestoreShutdownObserver.shared.register()
    }

    /// Trivial test that ensures this XCTestCase actually runs, forcing the
    /// XCTest runtime (and with it `testBundleDidFinish`) to be active for
    /// the entire integration pass.
    func testBundlePresenceGuard() {
        XCTAssertTrue(true)
    }
}
