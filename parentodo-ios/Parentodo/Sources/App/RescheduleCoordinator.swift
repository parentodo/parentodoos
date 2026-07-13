import Foundation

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

    private var debounceTask: Task<Void, Never>?
    let notificationCenter: NotificationScheduling
    private var todoRepository: (any TodoRepositoryProtocol)?
    private var currentFamilyId: String?

    /// Tracks which notification IDs are currently scheduled (for diff-based reconciliation).
    /// **Process-wide** — survives instance churn so successive coordinators share the same
    /// `toRemove = scheduledIdentifiers - newIdentifiers` accounting and don't lose the
    /// identifiers added by a prior instance (previously `private var` on each instance, which
    /// caused every new coordinator to see an empty set and fail to remove stale entries).
    @MainActor static var scheduledIdentifiers: Set<String> = []
    @MainActor static var scheduledSignatures: [String: String] = [:]

    /// Flips to true after the first reschedule of the process wipes the OS pending queue.
    /// **Process-wide** — `@State` identity churn would otherwise recreate a fresh
    /// coordinator, re-run `removeAllPendingNotifications()`, and destroy the pending
    /// notifications the previous instance just scheduled.
    @MainActor static var processLaunchCleanupDone = false

    #if DEBUG
    /// Resets process-wide static state. For test isolation only.
    @MainActor
    static func resetProcessLaunchCleanupForTesting() {
        processLaunchCleanupDone = false
        scheduledIdentifiers = []
        scheduledSignatures = [:]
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
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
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
    private static var habitStreaksFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("habit_streaks.json")
    }

    // MARK: - Init

    init(notificationCenter: NotificationScheduling) {
        self.notificationCenter = notificationCenter
        loadHabitStreaksFromDisk()
    }

    // MARK: - Configuration

    /// Load BriefingConfig from Firestore. Call after family is loaded.
    func loadBriefingConfig(familyId: String, repository: any TodoRepositoryProtocol) async {
        currentFamilyId = familyId
        todoRepository = repository
        do {
            briefingConfig = try await repository.fetchBriefingConfig(familyId: familyId)
        } catch {
            // Keep systemDefault on error
        }
    }

    // MARK: - AC16: Debounced Reschedule

    func schedulePendingReschedule() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(2))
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
        let authorized = await notificationCenter.isAuthorized()
        if authorized { return }
        do {
            let granted = try await notificationCenter.requestAuthorization()
            permissionDenied = !granted
        } catch {
            permissionDenied = true
        }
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
