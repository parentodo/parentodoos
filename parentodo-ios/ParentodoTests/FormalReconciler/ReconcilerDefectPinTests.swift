import Foundation
import Testing
@testable import Parentodo

/// Pins the RescheduleCoordinator defects F1, H1 and F2 (formal-scheduler design v2, section 5).
/// F1 and H1 are fixed by S6 and F2 by S7; each test asserts the fixed result.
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
        defer { coordinator.resetSession(signedOut: false) }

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

    @Test("F2: a denied drop links into the chain, and the granted pass linked after it queues everything",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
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
        // The denied pass links its drop behind pass 1's reconcile.
        try await yieldUntil("pass 2 linked its drop") { RescheduleCoordinator.reconciliationTail != tail1 }
        let tail2 = RescheduleCoordinator.reconciliationTail

        center.status = .authorized
        let pass3 = Task { await coordinator.performReschedule() }
        try await yieldUntil("pass 3 linked") { RescheduleCoordinator.reconciliationTail != tail2 }
        for _ in 0..<10 { await Task.yield() }
        center.releaseHeldAdd()
        await pass1.value
        await pass2.value
        await pass3.value

        let pending = Set(center.addedIdentifiers)
        let full = Set(center.addHistory)
        #expect(coordinator.permissionDenied == false)
        #expect(!full.isEmpty)
        // The drop runs after pass 1 commits and before pass 3 plans, so pass 3 queues everything again.
        #expect(pending == full, "pending: \(pending.sorted()), full: \(full.sorted())")
        #expect(Set(RescheduleCoordinator.scheduledIdentifiers) == pending)
    }

    @Test("S7: a denied pass on an idle chain has dropped when permissionAllowsScheduling returns",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func deniedDropOnIdleChain() async throws {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        coordinator.todos = [coverageTodo(id: "s7-a", title: "A", taskType: .dailyRecurringHabit)]
        await coordinator.performReschedule()
        #expect(!center.addedIdentifiers.isEmpty)
        #expect(!RescheduleCoordinator.scheduledIdentifiers.isEmpty)

        center.status = .denied
        let allowed = await coordinator.permissionAllowsScheduling()

        #expect(allowed == false)
        #expect(RescheduleCoordinator.scheduledIdentifiers.isEmpty)
        #expect(center.addedIdentifiers.isEmpty, "pending: \(center.addedIdentifiers)")
    }

    // MARK: - S8: the background refresh handler

    @Test("S8: the refresh handler completes the task only after its pass ends",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func refreshCompletesAfterPass() async throws {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        let coordinator = try await readyCoordinator(center: center, todoId: "s8-a")
        let task = FakeRefreshTask { center.addHistory.count }

        let work = BackgroundTaskRegistrar.handleRefresh(task: task, coordinator: coordinator, submit: {})
        await work.value

        #expect(!center.addHistory.isEmpty)
        #expect(task.completions == [true])
        #expect(task.addsAtCompletion == [center.addHistory.count], "completed before the pass's last add")
        #expect(Set(RescheduleCoordinator.scheduledIdentifiers) == Set(center.addedIdentifiers))
    }

    @Test("S8: not ready by the deadline: no pass, queue untouched, success false",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func refreshGivesUpWhenNotReady() async throws {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let sleeps = Counter()
        let coordinator = RescheduleCoordinator(notificationCenter: center, debounceSleep: { _ in sleeps.increment() })
        let task = FakeRefreshTask { center.addHistory.count }

        let work = BackgroundTaskRegistrar.handleRefresh(
            task: task, coordinator: coordinator, readinessDeadline: .seconds(1), submit: {}
        )
        await work.value

        #expect(task.completions == [false])
        #expect(sleeps.value == 4, "waits 4 steps of 250 ms for a 1 s deadline")
        #expect(center.addedIdentifiers == ["left-by-the-last-process"], "the launch wipe ran")
        #expect(center.addHistory.isEmpty)
        #expect(coordinator.rescheduleGeneration == 0, "a pass ran")
    }

    @Test("S8: the handler submits the next request first", ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func refreshSubmitsFirst() async throws {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        let coordinator = try await readyCoordinator(center: center, todoId: "s8-b")
        let task = FakeRefreshTask { center.addHistory.count }
        var submittedWith: (adds: Int, passes: Int)?

        let work = BackgroundTaskRegistrar.handleRefresh(task: task, coordinator: coordinator) {
            submittedWith = (center.addHistory.count, coordinator.rescheduleGeneration)
        }
        await work.value

        #expect(submittedWith?.adds == 0)
        #expect(submittedWith?.passes == 0)
        #expect(coordinator.rescheduleGeneration == 1)
        #expect(task.completions == [true])
    }

    @Test("S8: expiry while waiting for readiness completes the task once, with no pass",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func refreshExpiresWhileWaiting() async throws {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let waiting = Counter()
        // Waits until its task is cancelled, then throws CancellationError.
        let coordinator = RescheduleCoordinator(notificationCenter: center, debounceSleep: { _ in
            waiting.increment()
            for await _ in stream {}
            try Task.checkCancellation()
        })
        let task = FakeRefreshTask { center.addHistory.count }

        let work = BackgroundTaskRegistrar.handleRefresh(task: task, coordinator: coordinator, submit: {})
        try await yieldUntil("the handler waits for readiness") { waiting.value == 1 }
        task.expire()
        await work.value
        continuation.finish()

        #expect(task.completions == [false])
        #expect(center.addHistory.isEmpty)
        #expect(coordinator.rescheduleGeneration == 0)
    }

    // MARK: - S8b: the launch keeps the last process's queue until this process had a session

    @Test("S8b: the first activation of a process keeps the pending queue",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func firstActivationKeepsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.activateSession(NotificationSession(userId: "u", familyId: "f", generation: 1))

        #expect(center.addedIdentifiers == ["left-by-the-last-process"])
        #expect(center.removedIdentifiers.isEmpty)
    }

    @Test("S8b: a nil-session reset before any session keeps the pending queue",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func nilResetBeforeSessionKeepsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.resetSession(signedOut: false)

        #expect(center.addedIdentifiers == ["left-by-the-last-process"])
    }

    @Test("S8b: a reset after a session existed in this process clears the pending queue",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func resetAfterSessionClearsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        coordinator.activateSession(NotificationSession(userId: "u", familyId: "f", generation: 1))
        center.addedIdentifiers = ["scheduled-for-this-session"]

        coordinator.resetSession(signedOut: false)

        #expect(center.addedIdentifiers.isEmpty)
    }

    @Test("S8b: a sign-out reset clears the pending queue even before any session",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func signedOutResetClearsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.resetSession(signedOut: true)

        #expect(center.addedIdentifiers.isEmpty)
    }

    // The app's two sign-out events (ParentodoApp's user and flow changes) call these, so a sign-out that keeps the
    // last user's queue fails here, not only in a direct resetSession call (review fsched-pins finding 1).
    @Test("S8b: a user change away from a signed-in user clears the queue even before any session",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func userChangeFromUserClearsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-user"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.userChanged(from: "previous-user")

        #expect(center.addedIdentifiers.isEmpty)
    }

    @Test("S8b: a user change from no user (launch or sign-in) keeps the queue before any session",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func userChangeFromNoUserKeepsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-process"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.userChanged(from: nil)

        #expect(center.addedIdentifiers == ["left-by-the-last-process"])
    }

    @Test("S8b: leaving the main flow for login or onboarding clears the queue even before any session",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func leavingMainFlowClearsQueue() {
        resetProcessWideState()
        let center = PermissionStatusDouble()
        center.addedIdentifiers = ["left-by-the-last-user"]
        let coordinator = RescheduleCoordinator(notificationCenter: center)

        coordinator.leftMainFlow()

        #expect(center.addedIdentifiers.isEmpty)
    }

    // MARK: - Q-F4: a day or time-zone change re-plans

    @Test("Q-F4: a day or time-zone change arms the debounce in a ready session, and nothing before it is ready",
          ProcessWideStateSerialized(), .timeLimit(.minutes(1)))
    func dayAndZoneChangesArmTheDebounce() async throws {
        resetProcessWideState()
        let events = NotificationCenter()
        let debounce = DebounceGate()
        let coordinator = RescheduleCoordinator(
            notificationCenter: PermissionStatusDouble(),
            debounceSleep: { try await debounce.wait($0) },
            systemEvents: events
        )
        let session = NotificationSession(userId: "u", familyId: "f", generation: 1)
        coordinator.activateSession(session)
        defer { coordinator.resetSession(signedOut: false) }

        events.post(name: .NSSystemTimeZoneDidChange, object: nil)
        events.post(name: .NSCalendarDayChanged, object: nil)
        for _ in 0..<20 { await Task.yield() }
        #expect(!debounce.isArmed, "armed before the session was ready")

        await coordinator.loadBriefingConfig(familyId: "f", repository: MockTodoRepository())
        events.post(name: .NSSystemTimeZoneDidChange, object: nil)
        try await yieldUntil("the time-zone change arms the debounce") { debounce.isArmed }
        #expect(debounce.fire())
        events.post(name: .NSCalendarDayChanged, object: nil)
        try await yieldUntil("the day change arms the debounce") { debounce.isArmed }
    }

    private func readyCoordinator(center: PermissionStatusDouble, todoId: String) async throws -> RescheduleCoordinator {
        let coordinator = RescheduleCoordinator(notificationCenter: center)
        let session = NotificationSession(userId: "u", familyId: "f", generation: 1)
        coordinator.activateSession(session)
        await coordinator.loadBriefingConfig(familyId: "f", repository: MockTodoRepository())
        coordinator.todos = [coverageTodo(id: todoId, title: "A", taskType: .dailyRecurringHabit)]
        return coordinator
    }
}

/// A BGAppRefreshTask stand-in: records each completion and the OS add count at that moment.
private final class FakeRefreshTask: RefreshTaskHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var completed: [Bool] = []
    private var adds: [Int] = []
    private var expiration: (@Sendable () -> Void)?
    private let addCount: () -> Int

    init(addCount: @escaping () -> Int) {
        self.addCount = addCount
    }

    var completions: [Bool] { lock.withLock { completed } }
    var addsAtCompletion: [Int] { lock.withLock { adds } }

    func setTaskCompleted(success: Bool) {
        let count = addCount()
        lock.withLock {
            completed.append(success)
            adds.append(count)
        }
    }

    func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock { expiration = handler }
    }

    func expire() {
        lock.withLock { expiration }?()
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
