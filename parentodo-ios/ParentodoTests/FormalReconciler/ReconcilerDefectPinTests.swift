import Foundation
import Testing
@testable import Parentodo

/// Pins the RescheduleCoordinator defects F1, H1 and F2 (formal-scheduler design v2, section 5).
/// F1 and H1 are fixed by S6 and assert the fixed result. F2 asserts today's defective result
/// until S7 flips it.
@Suite("Reconciler defect pins", .serialized)
@MainActor
struct ReconcilerDefectPinTests {

    struct WaitTimedOut: Error, CustomStringConvertible {
        let what: String
        var description: String { "timed out waiting for \(what)" }
    }

    /// Yields the MainActor until `condition` holds. For steps that finish within a few hops.
    private func yieldUntil(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !condition() {
            guard ContinuousClock.now < deadline else { throw WaitTimedOut(what: what) }
            await Task.yield()
        }
    }

    private func resetProcessWideState() {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        RescheduleCoordinator.reconciliationTail = nil
    }

    @Test("F1: a pass that started before a newer pass plans from the Todos at the head of the chain",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func staleSnapshotPass() async throws {
        resetProcessWideState()
        let center = GatedStatusCenter()
        center.hold(2)
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        let todoA = coverageTodo(id: "f1-a", title: "A", taskType: .dailyRecurringHabit)
        let todoB = coverageTodo(id: "f1-b", title: "B", taskType: .dailyRecurringHabit)
        coordinator.todos = [todoA, todoB]

        let passA = Task { await coordinator.performReschedule() }
        await center.waitUntilParked(1)
        coordinator.todos = [todoA]
        let passB = Task { await coordinator.performReschedule() }
        await center.waitUntilParked(2)

        center.release(1)
        await passB.value
        let afterB = center.pendingIdentifiers
        center.release(0)
        await passA.value
        let afterA = center.pendingIdentifiers
        let claims = RescheduleCoordinator.scheduledIdentifiers.sorted()

        #expect(afterB.contains { $0.hasPrefix("f1-a") }, "afterB: \(afterB)")
        #expect(!afterB.contains { $0.hasPrefix("f1-b") }, "afterB: \(afterB)")
        // Pass A plans when it reaches the head of the chain, after B was removed.
        #expect(!afterA.contains { $0.hasPrefix("f1-b") }, "afterA: \(afterA)")
        #expect(claims == afterA.sorted(), "claims: \(claims), afterA: \(afterA)")
    }

    @Test("H1: a pass started while the session loads plans from the ready snapshot",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func passStartedWhileSessionLoads() async throws {
        resetProcessWideState()
        let center = GatedStatusCenter()
        center.hold(2)
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        let session = NotificationSession(userId: "u", familyId: "f", generation: 1)
        coordinator.activateSession(session)
        defer { coordinator.resetSession() }

        // A foreground pass while the session loads: current generation, no Todos yet.
        let early = Task { await coordinator.performReschedule() }
        await center.waitUntilParked(1)
        await coordinator.loadBriefingConfig(familyId: "f", repository: MockTodoRepository())
        coordinator.updateSnapshot(
            todos: [coverageTodo(id: "h1-a", title: "A", taskType: .dailyRecurringHabit)],
            members: [],
            for: session
        )
        // The real 2 s debounce fires and its pass parks as the second query.
        await center.waitUntilParked(2)
        let generation = coordinator.rescheduleGeneration
        center.release(1)
        try await coordinator.waitForRescheduleForTesting(after: generation)
        let afterDebounce = center.pendingIdentifiers
        center.release(0)
        await early.value
        let afterEarly = center.pendingIdentifiers

        #expect(afterDebounce.contains { $0.hasPrefix("h1-a") }, "afterDebounce: \(afterDebounce)")
        // The early pass plans when it reaches the head of the chain, from the ready snapshot.
        #expect(afterEarly == afterDebounce, "afterEarly: \(afterEarly), afterDebounce: \(afterDebounce)")
        #expect(RescheduleCoordinator.scheduledIdentifiers.sorted() == afterEarly.sorted())
    }

    @Test("F2: a denied drop and a queued granted reconcile", ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func deniedDropBesideGrantedReconcile() async throws {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.holdFirstAdd = true
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        coordinator.todos = [coverageTodo(id: "f2-a", title: "A", taskType: .dailyRecurringHabit)]

        let pass1 = Task { await coordinator.performReschedule() }
        await center.waitUntilAddEnters()
        let tail1 = RescheduleCoordinator.reconciliationTail
        center.status = .denied
        let pass2 = Task { await coordinator.performReschedule() }
        try await yieldUntil("pass 2 saw denied") { coordinator.permissionDenied }
        for _ in 0..<10 { await Task.yield() }
        // The defect: the denied pass waits on the chain but never links its drop into it.
        #expect(RescheduleCoordinator.reconciliationTail == tail1, "the denied drop linked into the chain")

        center.status = .authorized
        let pass3 = Task { await coordinator.performReschedule() }
        try await yieldUntil("pass 3 linked") { RescheduleCoordinator.reconciliationTail != tail1 }
        for _ in 0..<10 { await Task.yield() }
        center.releaseHeldAdd()
        await pass1.value
        await pass2.value
        await pass3.value

        let pending = Set(center.addedIdentifiers)
        let full = Set(center.addHistory)
        #expect(coordinator.permissionDenied == false)
        #expect(!full.isEmpty)
        // The unchained drop may run before or after pass 3's reconcile; the resume
        // order of MainActor awaiters is not stable, so either result is today's.
        #expect(pending.isEmpty || pending == full, "pending: \(pending.sorted()), full: \(full.sorted())")
        print("RECONCILER-PIN F2 pending=\(pending.isEmpty ? "empty" : "full")")
    }
}
