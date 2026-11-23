import Testing

/// Serializes a test against every other test that touches the same process-wide state.
///
/// Swift Testing's `.serialized` trait only orders tests inside its own suite;
/// the suite still runs in parallel with every other suite. `RescheduleCoordinator`
/// deliberately keeps its notification cache in process-wide statics
/// (`processLaunchCleanupDone`, `scheduledIdentifiers`, `sessionGeneration`,
/// `reconciliationTail`, the request identity cache), so tests that drive it from
/// different suites must also exclude each other.
///
/// Apply it per test: `@Test(ProcessWideStateSerialized(), "...")`. It is not a
/// suite trait here: a custom recursive `SuiteTrait` traps inside
/// `Runner.Plan._recursivelyApplyTraits` on Xcode 27.2, and a non-recursive one
/// never reaches the suite's tests.
struct ProcessWideStateSerialized: TestTrait, TestScoping {
    // Mirror `ParallelizationTrait`: scope the test function once instead of once
    // per case. Scoping each case too would nest the gate and deadlock.
    func scopeProvider(for test: Test, testCase: Test.Case?) -> Self? {
        testCase == nil ? self : nil
    }

    func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        try await ProcessWideStateGate.shared.run(function)
    }
}

/// Async mutex shared by every test that declares `ProcessWideStateSerialized`.
actor ProcessWideStateGate {
    static let shared = ProcessWideStateGate()

    private var held = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run(_ body: @Sendable () async throws -> Void) async throws {
        if held {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            held = true
        }
        defer { release() }
        try await body()
    }

    private func release() {
        if waiters.isEmpty {
            held = false
        } else {
            // Ownership transfers to the resumed waiter; the gate stays held.
            waiters.removeFirst().resume()
        }
    }
}
