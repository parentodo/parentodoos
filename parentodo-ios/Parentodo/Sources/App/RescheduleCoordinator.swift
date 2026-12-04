import Foundation
import OSLog

/// Coordinates notification rescheduling across the 2-track reminder system.
///
/// Wires together: TrackClassifier → Schedulers → SlotAllocator → NotificationScheduling.
/// Lives in App/ layer because it orchestrates platform-specific notification scheduling.
@Observable @MainActor
final class RescheduleCoordinator {

    // MARK: - State

    private(set) var permissionDenied = false

    /// Current todos and members — set by FamilyDataStore on change
    var todos: [Todo] = []
    var members: [FamilyMemberInfo] = []

    /// Per-window briefing schedule config, loaded from Firestore.
    private(set) var briefingConfig: BriefingConfig = .systemDefault

    /// Daily habit streaks keyed by todoId — persisted locally as JSON.
    private(set) var habitStreaks: [String: HabitStreak] = [:]

    // MARK: - Private

    static let logger = Logger(subsystem: "com.parentodo.app", category: "RescheduleCoordinator")
    private var debounceTask: Task<Void, Never>?
    private var dayObservers: [NSObjectProtocol] = []
    let notificationCenter: NotificationScheduling
    /// Where a pass reads "now" when its caller passes none.
    let clock: AppClock
    /// The debounce wait. It throws when the debounce task is cancelled.
    private let debounceSleep: @Sendable (Duration) async throws -> Void
    private var currentFamilyId: String?
    private(set) var session: NotificationSession?
    private var briefingConfigReady = false
    @MainActor static var sessionGeneration = UUID()
    @MainActor static var reconciliationTail: Task<Void, Never>?

    /// Tracks which notification IDs are currently scheduled (for diff-based reconciliation).
    /// **Process-wide** — survives instance churn so successive coordinators share the same
    /// `toRemove = scheduledIdentifiers - newIdentifiers` accounting and don't lose the
    /// identifiers added by a prior instance (previously `private var` on each instance, which
    /// caused every new coordinator to see an empty set and fail to remove stale entries).
    @MainActor static var scheduledIdentifiers: Set<String> = []

    /// Flips to true after the first reschedule of the process wipes the OS pending queue.
    /// **Process-wide** — `@State` identity churn would otherwise recreate a fresh
    /// coordinator, re-run `removeAllPendingNotifications()`, and destroy the pending
    /// notifications the previous instance just scheduled.
    @MainActor static var processLaunchCleanupDone = false

    /// Whether this process has had a session (S8b). Until it has, the pending queue is the last process's and a
    /// reset that is not a sign-out keeps it; the first ready pass's launch wipe replaces it.
    @MainActor static var sessionSeenInProcess = false

    #if DEBUG
    /// Resets process-wide static state. For test isolation only.
    @MainActor
    static func resetProcessLaunchCleanupForTesting() {
        processLaunchCleanupDone = false
        sessionSeenInProcess = false
        scheduledIdentifiers = []
        resetRequestIdentitiesForTesting()
        do {
            try FileManager.default.removeItem(at: habitStreaksFileURL)
        } catch CocoaError.fileNoSuchFile {
            // Idempotent reset: the persisted state may not exist yet.
        } catch {
            assertionFailure("Failed to reset persisted habit streaks: \(error)")
        }
    }

    /// Test-only generation that advances after each completed reschedule.
    private(set) var rescheduleGeneration = 0

    enum RescheduleWaitError: Error, Equatable {
        case timedOut(after: Int)
    }

    @MainActor
    func waitForRescheduleForTesting(after generation: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(60))
        while rescheduleGeneration <= generation {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else {
                throw RescheduleWaitError.timedOut(after: generation)
            }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    func finishRescheduleForTesting() {
        rescheduleGeneration += 1
    }
    #endif

    /// File URL for local HabitStreak persistence.
    static var habitStreaksFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("habit_streaks.json")
    }

    static func eraseHabitStreaksFile(at url: URL = habitStreaksFileURL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "eraseHabitStreaks"]))
        }
    }

    // MARK: - Init

    init(
        notificationCenter: NotificationScheduling,
        clock: AppClock = .device,
        debounceSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        systemEvents: NotificationCenter = .default
    ) {
        self.notificationCenter = notificationCenter
        self.clock = clock
        self.debounceSleep = debounceSleep
        loadHabitStreaksFromDisk()
        dayObservers = observeDayAndZoneChanges(on: systemEvents)
    }

    // MARK: - Configuration

    func activateSession(_ session: NotificationSession) {
        guard self.session != session else { return }
        // S8b: the first activation of a process keeps the last process's queue.
        let clearsQueue = Self.sessionSeenInProcess
        Self.logger.debug("activateSession clears: \(clearsQueue)")
        clearSession(clearingQueue: clearsQueue)
        Self.sessionSeenInProcess = true
        self.session = session
        currentFamilyId = session.familyId
    }

    func isReady(for session: NotificationSession) -> Bool {
        self.session == session && briefingConfigReady
    }

    func updateSnapshot(todos: [Todo], members: [FamilyMemberInfo], for session: NotificationSession) {
        guard isReady(for: session) else { return }
        self.todos = todos
        self.members = members
        schedulePendingReschedule()
    }

    /// A failed fetch keeps the existing system-default fallback, never the previous family's config.
    func loadBriefingConfig(familyId: String, repository: any TodoRepositoryProtocol) async {
        let generation = Self.sessionGeneration
        currentFamilyId = familyId
        let config: BriefingConfig
        do {
            config = try await repository.fetchBriefingConfig(familyId: familyId)
        } catch {
            config = .systemDefault
        }
        guard generation == Self.sessionGeneration, currentFamilyId == familyId,
              !Task.isCancelled else { return }
        briefingConfig = config
        briefingConfigReady = true
        Self.logger.debug("session ready")
    }

    // MARK: - AC16: Debounced Reschedule

    func schedulePendingReschedule() {
        debounceTask?.cancel()
        let sleep = debounceSleep
        debounceTask = Task { [weak self] in
            do {
                try await sleep(.seconds(2))
            } catch { return }
            guard let self, !Task.isCancelled else { return }
            await performReschedule()
        }
    }

    // MARK: - AC17: Foreground Reschedule

    func rescheduleOnForeground() {
        debounceTask?.cancel()
        debounceTask = nil
        Task { [weak self] in
            await self?.performReschedule()
        }
    }

    // MARK: - AC11: Permission Request

    func requestPermissionIfNeeded() async {
        if await notificationCenter.isAuthorized() {
            permissionDenied = false
            return
        }
        do {
            let granted = try await notificationCenter.requestAuthorization()
            permissionDenied = !granted
        } catch {
            permissionDenied = true
        }
    }

    /// False while the OS reports a refusal. Denial drops the process-wide claim so no
    /// reminder is reported as scheduled; not-determined keeps the pre-existing behavior.
    func permissionAllowsScheduling() async -> Bool {
        switch await permissionStatus() {
        case .authorized:
            permissionDenied = false
            return true
        case .notDetermined:
            return true
        case .denied:
            permissionDenied = true
            // The drop joins the reconciliation chain: it runs after every pass linked before it
            // (one that started while authorized may still be committing its adds) and before
            // every pass linked after it.
            let previous = Self.reconciliationTail
            let link = Task { @MainActor in
                await previous?.value
                self.dropScheduledClaims()
            }
            Self.reconciliationTail = link
            await link.value
            return false
        }
    }

    /// Prefers the wrapper's tri-state status; conformers that only report a Bool fall
    /// back to `isAuthorized()` plus the last refusal this coordinator observed.
    private func permissionStatus() async -> NotificationPermissionStatus {
        if let provider = notificationCenter as? any NotificationPermissionStatusProviding {
            return await provider.permissionStatus()
        }
        if await notificationCenter.isAuthorized() { return .authorized }
        return permissionDenied ? .denied : .notDetermined
    }

    func dropScheduledClaims() {
        notificationCenter.removePendingNotifications(withIdentifiers: Array(Self.scheduledIdentifiers))
        Self.scheduledIdentifiers = []
    }

    // MARK: - HabitStreak Persistence

    private func loadHabitStreaksFromDisk() {
        let url = Self.habitStreaksFileURL
        guard let data = try? Data(contentsOf: url),
              let streaks = try? JSONDecoder().decode([String: HabitStreak].self, from: data) else {
            return
        }
        habitStreaks = streaks
    }

    private func saveHabitStreamsToDisk() {
        guard let data = try? JSONEncoder().encode(habitStreaks) else { return }
        try? data.write(to: Self.habitStreaksFileURL, options: .atomic)
    }

    /// Update a habit streak after todo completion/miss. Persists to disk.
    func recordHabitCompletion(todoId: String, on date: Date) {
        var streak = habitStreaks[todoId] ?? HabitStreak(todoId: todoId)
        streak.recordCompletion(on: date)
        habitStreaks[todoId] = streak
        saveHabitStreamsToDisk()
    }

    func recordHabitMiss(todoId: String, on date: Date) {
        var streak = habitStreaks[todoId] ?? HabitStreak(todoId: todoId)
        streak.recordMiss(on: date)
        habitStreaks[todoId] = streak
        saveHabitStreamsToDisk()
    }

}

// MARK: - Background refresh (S8)

extension RescheduleCoordinator {
    /// One pass for the background refresh, once the session is ready. While it is not, waits in
    /// 250 ms steps of the debounce sleeper up to `deadline`; when the session is still not ready, or
    /// the wait is cancelled, returns false without a pass, so the launch wipe never runs before the
    /// session is known. A ready pass replaces an armed debounce, as `rescheduleOnForeground` does.
    func rescheduleWhenReady(deadline: Duration) async -> Bool {
        let step = Duration.milliseconds(250)
        var waited = Duration.zero
        while !(session != nil && briefingConfigReady) {
            guard waited < deadline else { return false }
            do {
                try await debounceSleep(step)
            } catch {
                return false
            }
            waited += step
        }
        guard !Task.isCancelled else { return false }
        debounceTask?.cancel()
        debounceTask = nil
        await performReschedule()
        return true
    }
}

// MARK: - Session reset (S8b)

extension RescheduleCoordinator {
    /// The signed-in user changed. A change away from a user is a sign-out and clears the queue; a change from no
    /// user (launch, sign-in) is not, so before this process had a session it keeps the queue (S8b).
    func userChanged(from previousUserId: String?, caller: String = #fileID, line: Int = #line) {
        resetSession(signedOut: previousUserId != nil, caller: caller, line: line)
    }

    /// The app flow changed. Leaving main for login or onboarding is a sign-out. Any other change, including a
    /// launch that shows start before its session check returns, decides nothing: a screen is not a session state.
    func flowChanged(
        from old: AppState.AppFlow, to new: AppState.AppFlow, caller: String = #fileID, line: Int = #line
    ) {
        guard old == .main, new == .login || new == .onboarding else { return }
        resetSession(signedOut: true, caller: caller, line: line)
    }

    /// How the launch's session check ended (RootView's checkExistingSession).
    enum LaunchSessionCheck { case validSession, noValidSession }

    /// Owner Q2/Q10 (2026-11-25): only an explicit "no valid session" result clears the pending queue the last process
    /// left; the delivered notifications stay (Q9). A valid session, or a check that has not returned, clears nothing
    /// (S8b keeps the queue until the session is ready).
    func launchSessionChecked(_ result: LaunchSessionCheck) {
        Self.logger.debug("launch session check: \(String(describing: result), privacy: .public)")
        guard result == .noValidSession, session == nil else { return }
        Self.scheduledIdentifiers = []
        notificationCenter.removeAllPendingNotifications()
    }

    /// A reset with no new session: a sign-out, or a session that is gone or not loaded yet. Before this process had
    /// a session, a reset that is not a sign-out keeps the pending queue (S8b). signedOut has no default: a caller
    /// that forgot it would keep the last user's reminders.
    func resetSession(signedOut: Bool, caller: String = #fileID, line: Int = #line) {
        let clearsQueue = signedOut || Self.sessionSeenInProcess
        Self.logger.debug(
            "resetSession from \(caller, privacy: .public):\(line), signed out: \(signedOut), clears: \(clearsQueue)"
        )
        clearSession(clearingQueue: clearsQueue)
    }

    private func clearSession(clearingQueue: Bool) {
        debounceTask?.cancel()
        debounceTask = nil
        Self.sessionGeneration = UUID()
        session = nil
        currentFamilyId = nil
        briefingConfigReady = false
        briefingConfig = .systemDefault
        todos = []
        members = []
        habitStreaks = [:]
        Self.scheduledIdentifiers = []
        guard clearingQueue else { return }
        notificationCenter.removeAllPendingNotifications()
        notificationCenter.removeAllDeliveredNotifications()
    }
}

// MARK: - Day and time-zone changes (Q-F4)

extension RescheduleCoordinator {
    /// Re-plans on a day or time-zone change, as a Todo change does: a Todo can become promoted at midnight, and
    /// every one-shot moves with the day. A suspended app gets these notifications when it resumes; the
    /// background refresh covers a day it never resumes on.
    func observeDayAndZoneChanges(on center: NotificationCenter) -> [NSObjectProtocol] {
        [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.dayOrZoneChanged() }
            }
        }
    }

    func dayOrZoneChanged() {
        guard session != nil, briefingConfigReady else { return }
        Self.logger.debug("day or time zone changed: debounce armed")
        schedulePendingReschedule()
    }
}
