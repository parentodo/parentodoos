import Foundation
@testable import Parentodo

/// One step of a TLC trace the driver can take. Internal model steps (ReconcileStart, Drop, LinkedDrop)
/// are not actions: they run inside the release that enables them.
enum SeedAction: Equatable, Sendable {
    case activate(generation: Int)
    case ready(world: [AbstractValue])
    case change(world: [AbstractValue])
    case reset(signedOut: Bool)
    case flipPermission(denied: Bool)
    case start(foreground: Bool)
    case permissionReturns(pass: Int)
    case trailingCheckReturns(pass: Int)
    case addReturns(pass: Int, ok: Bool)
    case midnight
    case relaunch
    /// RefreshFire: the background refresh handler runs; a pass starts only in a ready session.
    case refresh
    /// EnterForeground: a background launch's app comes to the screen. Model-only: nothing to drive.
    case enterForeground
}

/// The model's day, read by the coordinator's clock.
final class DayBox: @unchecked Sendable {
    private let lock = NSLock()
    private var day = 0
    var value: Int { lock.withLock { day } }
    func advance() { lock.withLock { day += 1 } }
}

/// What the driver compares after a step: the OS queue, the claims, the parked gates, whether the debounce
/// is armed, how many passes finished, whether the last permission check a pass finished was a refusal,
/// and how many passes linked into reconciliationTail. The last two show that a released pass ran to its
/// next await even when nothing else visible changes (a denied pass that waits, an allowed one that
/// queues). The model's pass ids are not observable, so they are not in it.
struct SeedProjection: Hashable, Sendable, CustomStringConvertible {
    let live: Set<AbstractRequest>
    let claims: Set<String>
    let gates: [String]
    let debounceArmed: Bool
    let completedPasses: Int
    let deniedSeen: Bool
    let links: Int

    init(
        live: [AbstractRequest], claims: [String], gates: [String], debounceArmed: Bool,
        completedPasses: Int, deniedSeen: Bool, links: Int
    ) {
        self.live = Set(live)
        self.claims = Set(claims)
        self.gates = gates.sorted()
        self.debounceArmed = debounceArmed
        self.completedPasses = completedPasses
        self.deniedSeen = deniedSeen
        self.links = links
    }

    var description: String {
        "live=\(live.map(\.description).sorted()) claims=\(claims.sorted()) gates=\(gates) "
            + "debounce=\(debounceArmed) completed=\(completedPasses) denied=\(deniedSeen) links=\(links)"
    }
}

struct SeedStep: Sendable {
    let action: SeedAction
    let expected: SeedProjection
    /// The gate each model pass waits at after the step: "permission" or "add <abstract id>".
    let passGates: [Int: String]

    init(_ action: SeedAction, expect expected: SeedProjection, passGates: [Int: String]) {
        self.action = action
        self.expected = expected
        self.passGates = passGates
    }
}

struct SeedTrace: Sendable {
    let name: String
    let world: [AbstractValue]
    let steps: [SeedStep]
    /// A background launch: the OS queue starts with what the previous process scheduled (model Init with bg).
    var background = false
}

struct ReplayFailure: Error, CustomStringConvertible {
    let description: String
}

/// Drives RescheduleCoordinator through a TLC trace with the gated center (S1), the debounce gate (S3),
/// the clock (S2) and the concretizer (S5), and compares the projection after every step.
@MainActor
final class FormalReconcilerDriver {
    private(set) var center = GatedNotificationCenter(gating: true)
    private(set) var debounce: DebounceGate
    private(set) var coordinator: RescheduleCoordinator
    private let day = DayBox()
    /// The driver's own NotificationCenter for the day change, so no other test's coordinator hears it.
    private let systemEvents = NotificationCenter()
    private var session: NotificationSession?
    private var labels: [Int: GatedNotificationCenter.Gate] = [:]
    /// Passes started on the current coordinator, and those that finished on coordinators a relaunch replaced.
    private var started = 0
    private var completedBefore = 0
    private var completedBase: Int
    private var lastTail: Task<Void, Never>?
    private var links = 0
    /// Every refresh the driver ran, and whether the model starts a pass for it.
    private var refreshes: [(task: DriverRefreshTask, ran: Bool)] = []
    private var submits = 0
    /// Set by tearDown when a refresh task was not completed exactly once with its pass's outcome.
    private(set) var refreshProblem: String?

    init() {
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        RescheduleCoordinator.reconciliationTail = nil
        let debounce = DebounceGate()
        self.debounce = debounce
        let day = self.day
        coordinator = RescheduleCoordinator(
            notificationCenter: center,
            clock: ReconcilerConcretizer.clock { day.value },
            debounceSleep: { try await debounce.wait($0) },
            systemEvents: systemEvents
        )
        completedBase = coordinator.rescheduleGeneration
    }

    /// One release resumes one pass, so at most one link lands between two looks at the tail.
    private func observeTail() {
        let tail = RescheduleCoordinator.reconciliationTail
        if let tail, tail != lastTail { links += 1 }
        lastTail = tail
    }

    var projection: SeedProjection {
        observeTail()
        return SeedProjection(
            live: center.pendingRequests.map(ReconcilerConcretizer.project),
            claims: RescheduleCoordinator.scheduledIdentifiers.map(ReconcilerConcretizer.abstractId),
            gates: center.gates.map { Self.abstractKind($0.kind) },
            debounceArmed: debounce.isArmed,
            completedPasses: completedBefore + coordinator.rescheduleGeneration - completedBase,
            deniedSeen: coordinator.permissionDenied,
            links: links
        )
    }

    func perform(_ action: SeedAction) async throws {
        observeTail()
        switch action {
        case .activate(let generation):
            let session = ReconcilerConcretizer.session(generation)
            self.session = session
            coordinator.activateSession(session)
        case .ready(let world):
            guard let session else { throw ReplayFailure(description: "ready without a session") }
            await coordinator.loadBriefingConfig(familyId: session.familyId, repository: MockTodoRepository())
            coordinator.updateSnapshot(todos: ReconcilerConcretizer.todos(world), members: [], for: session)
        case .change(let world):
            if let session {
                coordinator.updateSnapshot(todos: ReconcilerConcretizer.todos(world), members: [], for: session)
            }
        case .reset(let signedOut):
            session = nil
            coordinator.resetSession(signedOut: signedOut)
        case .flipPermission(let denied):
            center.status = denied ? .denied : .authorized
        case .start(let foreground):
            started += 1
            if foreground {
                coordinator.rescheduleOnForeground()
            } else if !debounce.fire() {
                throw ReplayFailure(description: "Start(debounce) with no armed debounce")
            }
        case .permissionReturns(let pass), .trailingCheckReturns(let pass):
            try release(pass: pass, kind: "permission", ok: true)
            await yieldToReleasedPass()
        case .addReturns(let pass, let ok):
            try release(pass: pass, kind: nil, ok: ok)
            await yieldToReleasedPass()
        case .midnight:
            // Every one-shot of the day has fired; the claims are not re-read (model L5).
            day.advance()
            center.removeAllPendingNotifications()
            // Q-F4: the coordinator hears the day change; in a ready session it arms the debounce.
            systemEvents.post(name: .NSCalendarDayChanged, object: nil)
            // The observer hops to the MainActor in a Task; let it run before the next step, which may cancel
            // the debounce it arms (settle cannot wait for it when the debounce was already armed).
            await Task.yield()
        case .relaunch:
            try await relaunch()
        case .refresh:
            let ran = session.map { coordinator.isReady(for: $0) } ?? false
            let task = DriverRefreshTask()
            refreshes.append((task, ran))
            let work = BackgroundTaskRegistrar.handleRefresh(
                task: task, coordinator: coordinator, readinessDeadline: .zero
            ) { submits += 1 }
            guard submits == refreshes.count else {
                throw ReplayFailure(description: "the refresh handler did not submit the next request")
            }
            if ran {
                started += 1
            } else {
                // Outside a ready session the handler gives up at once; a pass would park at a gate here.
                _ = work
                let deadline = ContinuousClock.now.advanced(by: .seconds(60))
                while task.completions.isEmpty {
                    guard ContinuousClock.now < deadline else {
                        throw ReplayFailure(description: "a refresh outside a ready session did not complete at once")
                    }
                    await Task.yield()
                }
            }
        case .enterForeground:
            break
        }
    }

    /// A background launch (model Init with bg) finds the queue the previous process left: what a ready pass
    /// of session 0 scheduled for the initial world on day 0. A throwaway coordinator on an ungated center
    /// schedules it; the statics then reset as at a relaunch, and the driver's coordinator runs over a center
    /// that keeps that queue.
    func seedPreviousProcess(world: [AbstractValue]) async {
        let previousCenter = GatedNotificationCenter(gating: false)
        let previous = RescheduleCoordinator(
            notificationCenter: previousCenter, clock: ReconcilerConcretizer.clock { 0 }, systemEvents: NotificationCenter()
        )
        let session = ReconcilerConcretizer.session(0)
        previous.activateSession(session)
        await previous.loadBriefingConfig(familyId: session.familyId, repository: MockTodoRepository())
        previous.todos = ReconcilerConcretizer.todos(world)
        await previous.performReschedule()
        center = GatedNotificationCenter(gating: true, keepingQueueOf: previousCenter)
        RescheduleCoordinator.sessionGeneration = UUID()
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        RescheduleCoordinator.reconciliationTail = nil
        startProcess()
    }

    private func startProcess() {
        let debounce = DebounceGate()
        self.debounce = debounce
        let day = self.day
        coordinator = RescheduleCoordinator(
            notificationCenter: center,
            clock: ReconcilerConcretizer.clock { day.value },
            debounceSleep: { try await debounce.wait($0) },
            systemEvents: systemEvents
        )
        completedBase = coordinator.rescheduleGeneration
    }

    /// The process dies and launches cold: the OS queue and the permission survive, the statics reset, and every
    /// pass of the old process ends against a discarded queue before the new coordinator exists.
    private func relaunch() async throws {
        completedBefore += coordinator.rescheduleGeneration - completedBase
        let old = coordinator
        let oldCenter = center
        center = GatedNotificationCenter(gating: true, keepingQueueOf: oldCenter)
        RescheduleCoordinator.sessionGeneration = UUID()
        old.resetSession(signedOut: false)
        oldCenter.releaseAll()
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while old.rescheduleGeneration - completedBase < started {
            guard ContinuousClock.now < deadline else {
                throw ReplayFailure(description: "relaunch: a pass of the old process did not end")
            }
            await Task.yield()
        }
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        RescheduleCoordinator.reconciliationTail = nil
        startProcess()
        started = 0
        session = nil
        labels = [:]
        lastTail = nil
    }

    /// Waits until the projection equals one of the candidates and returns its index. Gates and passes
    /// settle within a few MainActor hops; the deadline only turns a hang into a named failure.
    func settle(to candidates: [SeedProjection], step: String) async throws -> Int {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while true {
            if let index = candidates.firstIndex(of: projection) { return index }
            guard ContinuousClock.now < deadline else {
                throw ReplayFailure(description: "\(step): reached \(projection)\nexpected one of\n"
                    + candidates.map(\.description).joined(separator: "\n"))
            }
            await Task.yield()
        }
    }

    /// Labels each newly parked gate with the model pass that waits at it. Two passes waiting at the same
    /// kind of gate are interchangeable: releasing either gives the same projection.
    func label(_ passGates: [Int: String], step: String) throws {
        let parked = center.gates
        labels = labels.filter { parked.contains($0.value) }
        for (pass, kind) in passGates.sorted(by: { $0.key < $1.key }) {
            if let gate = labels[pass], Self.abstractKind(gate.kind) == kind { continue }
            let taken = Set(labels.values)
            guard let gate = parked.first(where: { !taken.contains($0) && Self.abstractKind($0.kind) == kind }) else {
                throw ReplayFailure(description: "\(step): no parked \(kind) gate for pass \(pass)")
            }
            labels[pass] = gate
        }
    }

    /// Releases every gate and waits until every started pass has finished, so no Task outlives the test
    /// holding the process-wide statics.
    func tearDown() async {
        center.releaseAll()
        coordinator.resetSession(signedOut: false)
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while coordinator.rescheduleGeneration - completedBase < started, ContinuousClock.now < deadline {
            await Task.yield()
        }
        while refreshes.contains(where: { $0.task.completions.isEmpty }), ContinuousClock.now < deadline {
            await Task.yield()
        }
        refreshProblem = refreshes.enumerated().first { $0.element.task.completions != [$0.element.ran] }.map {
            "refresh \($0.offset + 1): task completions \($0.element.task.completions), expected [\($0.element.ran)]"
        }
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()
        RescheduleCoordinator.reconciliationTail = nil
    }

    private func release(pass: Int, kind: String?, ok: Bool) throws {
        guard let gate = labels.removeValue(forKey: pass) else {
            throw ReplayFailure(description: "pass \(pass) waits at no gate")
        }
        if let kind, Self.abstractKind(gate.kind) != kind {
            throw ReplayFailure(description: "pass \(pass) waits at \(gate.kind), not \(kind)")
        }
        center.release(gate, ok: ok)
    }

    /// The released call resumes on the MainActor queue ahead of this yield, so the pass has run to its next await.
    private func yieldToReleasedPass() async {
        await Task.yield()
    }

    private static func abstractKind(_ kind: GatedNotificationCenter.GateKind) -> String {
        switch kind {
        case .permission: "permission"
        case .add(let identifier): "add \(ReconcilerConcretizer.abstractId(identifier))"
        }
    }
}

extension FormalReconcilerDriver {
    /// Replays branches that share their actions up to a point through a fresh driver. After each step the
    /// branches whose expectation Swift did not reach are dropped. Returns the branch Swift followed to its end.
    static func replay(_ branches: [SeedTrace]) async throws -> SeedTrace {
        let driver = FormalReconcilerDriver()
        var alive = branches
        var index = 0
        do {
            if let first = alive.first, first.background {
                await driver.seedPreviousProcess(world: first.world)
            }
            while let first = alive.first, index < first.steps.count {
                let action = first.steps[index].action
                guard alive.allSatisfy({ index < $0.steps.count && $0.steps[index].action == action }) else {
                    throw ReplayFailure(description: "branches disagree on step \(index + 1)")
                }
                let step = "\(first.name) step \(index + 1) \(action)"
                try await driver.perform(action)
                let candidates = alive.map { $0.steps[index].expected }
                let reached = try await driver.settle(to: candidates, step: step)
                alive = alive.filter { $0.steps[index].expected == candidates[reached] }
                try driver.label(alive[0].steps[index].passGates, step: step)
                index += 1
            }
        } catch {
            await driver.tearDown()
            throw error
        }
        await driver.tearDown()
        if let problem = driver.refreshProblem { throw ReplayFailure(description: problem) }
        guard let reached = alive.first, index == reached.steps.count else {
            throw ReplayFailure(description: "no branch reached its last step")
        }
        return reached
    }
}

/// The driver's BGAppRefreshTask stand-in: records each completion.
final class DriverRefreshTask: RefreshTaskHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var completed: [Bool] = []

    var completions: [Bool] { lock.withLock { completed } }

    func setTaskCompleted(success: Bool) {
        lock.withLock { completed.append(success) }
    }

    func setExpirationHandler(_ handler: @escaping @Sendable () -> Void) {}
}
