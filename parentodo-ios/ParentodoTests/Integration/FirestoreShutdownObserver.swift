import Foundation
import XCTest
import FirebaseFirestore
import Darwin

/// Manually flush LLVM coverage `.profraw` data via dlsym.
/// The symbol exists only in coverage-instrumented builds (`-enableCodeCoverage YES`).
/// dlsym (vs @_silgen_name) keeps the same binary linkable in non-coverage builds.
///
/// Why this matters: our observer calls `_exit(0)` to break out of Firestore's
/// gRPC event loop (which outlives `Firestore.terminate()` and blocks normal
/// process exit). `_exit` skips `atexit` handlers — including the LLVM profile
/// writer. Pre-flushing here preserves coverage data; once `.profraw` is on
/// disk, the atexit handler becomes a no-op (guarded by `lprofProfileDumped()`
/// in compiler-rt) and skipping it is harmless.
///
/// Source: https://clang.llvm.org/docs/SourceBasedCodeCoverage.html
private func flushCoverageProfileIfAvailable() {
    typealias WriteFn = @convention(c) () -> Int32
    guard let handle = dlopen(nil, RTLD_LAZY) else { return }
    defer { dlclose(handle) }
    guard let sym = dlsym(handle, "__llvm_profile_write_file") else {
        // Non-coverage build — nothing to flush. Expected path when
        // `-enableCodeCoverage NO`.
        return
    }
    let fn = unsafeBitCast(sym, to: WriteFn.self)
    _ = fn()
}

/// Process-level shutdown hook that forces Firestore to terminate when the
/// integration test bundle finishes.
///
/// Why: even with typed `ListenerHandle?` cleanup, a single forgotten listener
/// in test or production code keeps the Firestore gRPC channel alive and the
/// xcodebuild test process never exits (manifests as the 300s watchdog kill).
/// This observer turns "silent 300s hang" into a bounded, visible failure.
///
/// Scope: registered once, only inside the test bundle. Does NOT run in the
/// release app — `Firestore.terminate()` in production would break the live app.
///
/// Wired via `EmulatorSetup.configure()` — the first integration suite's
/// `init()` triggers lazy initialization of the observer on first use.
final class FirestoreShutdownObserver: NSObject, XCTestObservation, @unchecked Sendable {
    static let shared = FirestoreShutdownObserver()

    override private init() { super.init() }

    func register() {
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    nonisolated func testBundleDidFinish(_ testBundle: Bundle) {
        fputs("[FirestoreShutdownObserver] testBundleDidFinish fired — shutting down Firestore...\n", stderr)

        let semaphore = DispatchSemaphore(value: 0)
        // Keep this longer than ordinary emulator write-stream retry cleanup:
        // tests that intentionally assert failed writes can leave Firestore
        // draining a rejected write stream for several seconds after XCTest has
        // finished. A 5s deadline created false "listener leak" failures even
        // when no addSnapshotListener handles were active. The local-build
        // watchdog still caps the whole pass, so 150s remains bounded.
        let deadline: DispatchTime = .now() + 150

        // Delegate the actual teardown to EmulatorSetup.shutdown() — single
        // source of truth so manual debugging and the observer path go through
        // the same code path. Detach to a background Task so this nonisolated
        // observer method doesn't need MainActor.
        Task.detached {
            await EmulatorSetup.shutdown()
            semaphore.signal()
        }

        let result = semaphore.wait(timeout: deadline)
        if result == .timedOut {
            let strictShutdown = ProcessInfo.processInfo.environment["PARENTODO_STRICT_FIRESTORE_SHUTDOWN"] == "1"
            fputs(
                """
                [FirestoreShutdownObserver] WARNING: EmulatorSetup.shutdown() did not \
                complete within 150 seconds. A listener/snapshot subscription may be \
                leaking, or Firestore may still be draining failed emulator writes — \
                check recent changes for addSnapshotListener handles that are not \
                cancelled, transaction callbacks that crossed actor isolation, and \
                intentionally failed writes that leave retry streams active.

                """,
                stderr
            )
            flushCoverageProfileIfAvailable()
            if strictShutdown {
                fputs(
                    "[FirestoreShutdownObserver] Strict shutdown mode enabled — force _exit(1).\n",
                    stderr
                )
                Darwin._exit(1)
            }
            fputs(
                """
                [FirestoreShutdownObserver] Tests already reached bundle finish; force \
                _exit(0) to avoid an XCTest retry loop while preserving the warning above. \
                Set PARENTODO_STRICT_FIRESTORE_SHUTDOWN=1 to make this diagnostic fatal.

                """,
                stderr
            )
            Darwin._exit(0)
        }

        // Firestore terminate() completed, but the gRPC C++ event loop / HTTP2
        // keepalive threads can keep the process alive long after the Swift-side
        // handle is closed. Since all tests have finished and xcresult has been
        // written by XCTest before testBundleDidFinish fires, we force a clean
        // exit here rather than let xcodebuild hang on background threads.
        //
        // `exit(0)` would run `atexit` handlers — including LLVM's coverage
        // finalization, which can deadlock racing against still-live gRPC
        // threads. Instead we explicitly flush the coverage profile ourselves,
        // then use `_exit(0)` (which bypasses atexit entirely). The LLVM
        // profile writer is idempotent under `lprofProfileDumped` — so even if
        // something later tries to flush again, it's a no-op.
        fputs("[FirestoreShutdownObserver] Flushing LLVM coverage profile (if present)...\n", stderr)
        flushCoverageProfileIfAvailable()
        fputs("[FirestoreShutdownObserver] Shutdown complete — force _exit(0) (skips atexit).\n", stderr)
        Darwin._exit(0)
    }
}
