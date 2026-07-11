import Foundation

// swiftlint:disable type_body_length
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
    private let notificationCenter: NotificationScheduling
    private var todoRepository: (any TodoRepositoryProtocol)?
    private var currentFamilyId: String?

    /// Tracks which notification IDs are currently scheduled (for diff-based reconciliation).
    /// **Process-wide** — survives instance churn so successive coordinators share the same
    /// `toRemove = scheduledIdentifiers - newIdentifiers` accounting and don't lose the
    /// identifiers added by a prior instance (previously `private var` on each instance, which
    /// caused every new coordinator to see an empty set and fail to remove stale entries).
    @MainActor private static var scheduledIdentifiers: Set<String> = []
    @MainActor private static var scheduledSignatures: [String: String] = [:]

    /// Flips to true after the first reschedule of the process wipes the OS pending queue.
    /// **Process-wide** — `@State` identity churn would otherwise recreate a fresh
    /// coordinator, re-run `removeAllPendingNotifications()`, and destroy the pending
    /// notifications the previous instance just scheduled.
    @MainActor private static var processLaunchCleanupDone = false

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

    private func finishRescheduleForTesting() {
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

    // MARK: - Core Scheduling Engine

    // swiftlint:disable cyclomatic_complexity function_body_length
    private func performReschedule() async {
        let now = Date()
        let openTodos = todos.filter { $0.status.isActive }

        // First reschedule of the session: wipe any notifications that survived from
        // a previous launch. `scheduledIdentifiers` is in-memory, so without this the
        // diff below cannot remove identifiers the OS still holds from last session.
        if !Self.processLaunchCleanupDone {
            notificationCenter.removeAllPendingNotifications()
            Self.processLaunchCleanupDone = true
        }

        // Step 1: Classify todos into tracks
        var track1Todos: [Todo] = []
        var track2Todos: [Todo] = []

        for todo in openTodos {
            // Check auto-promotion first
            if let promotion = PromotionEngine.checkAutoPromotion(
                todo: todo, today: now
            ) {
                // Promoted → treat as Track 1
                _ = promotion // promotion record would be persisted to Firestore in future
                track1Todos.append(todo)
            } else {
                switch TrackClassifier.classify(todo: todo) {
                case .track1Individual:
                    track1Todos.append(todo)
                case .track2Briefing:
                    track2Todos.append(todo)
                }
            }
        }

        // Step 2: Generate descriptors from each scheduler
        var fixedDescriptors: [NotificationDescriptor] = []
        var dynamicDescriptors: [NotificationDescriptor] = []

        // Track 1: Hard Legal Deadline → dynamic (one-shot T-7/T-3/T-1/T-0)
        for todo in track1Todos where todo.taskType == .hardLegalDeadline {
            let descs = HardLegalScheduler.schedule(for: todo, now: now)
            dynamicDescriptors.append(contentsOf: descs)
        }

        // Track 1: Daily Habit → fixed (repeating initial) + dynamic (follow-ups)
        let habitTodos = track1Todos.filter {
            $0.taskType == .dailyRecurringHabit
        }
        let habitInitials = DailyHabitScheduler.initialDescriptors(
            for: habitTodos, now: now
        ).map { descriptor in
            guard let todoId = descriptor.userInfo[NotificationUserInfoKey.todoId],
                  let suggestion = habitStreaks[todoId]?.missRecoverySuggestion else {
                return descriptor
            }
            return NotificationDescriptor(
                identifier: descriptor.identifier,
                title: descriptor.title,
                body: suggestion,
                triggerDate: descriptor.triggerDate,
                repeats: descriptor.repeats,
                priority: descriptor.priority,
                categoryIdentifier: descriptor.categoryIdentifier,
                userInfo: descriptor.userInfo
            )
        }
        fixedDescriptors.append(contentsOf: habitInitials)

        for todo in habitTodos {
            let streak = habitStreaks[todo.id]

            // AC23: Cooldown — skip follow-ups for habits in every-other-day mode
            if let streak, streak.shouldCooldown {
                // Skip follow-up notifications for today; initial repeating alarm still fires
                continue
            }

            var followUps = DailyHabitScheduler.followUpDescriptors(
                for: todo, forDate: now, now: now
            )

            // AC23: Miss recovery — prepend suggestion to notification body
            if let streak, let suggestion = streak.missRecoverySuggestion {
                followUps = followUps.map { desc in
                    NotificationDescriptor(
                        identifier: desc.identifier,
                        title: desc.title,
                        body: suggestion,
                        triggerDate: desc.triggerDate,
                        repeats: desc.repeats,
                        priority: desc.priority,
                        categoryIdentifier: desc.categoryIdentifier,
                        userInfo: desc.userInfo
                    )
                }
            }

            dynamicDescriptors.append(contentsOf: followUps)
        }

        // Track 2: Briefing → fixed (repeating window notifications)
        let briefingDescs = BriefingScheduler.descriptors(
            track2Todos: track2Todos, today: now, briefingConfig: briefingConfig
        )
        // Briefing descriptors with repeats:true go to fixed, others to dynamic
        for desc in briefingDescs {
            if desc.repeats {
                fixedDescriptors.append(desc)
            } else {
                dynamicDescriptors.append(desc)
            }
        }

        // Step 3: Allocate within 64-slot budget
        let allocated = SlotAllocator.allocate(
            fixed: fixedDescriptors, dynamic: dynamicDescriptors
        )

        // Step 4: Diff-based reconciliation
        let newIdentifiers = Set(allocated.map(\.identifier))
        let newSignatures = Dictionary(uniqueKeysWithValues: allocated.map {
            ($0.identifier, Self.descriptorSignature(for: $0))
        })
        let changedIdentifiers = Set(newIdentifiers.filter {
            guard let oldSignature = Self.scheduledSignatures[$0],
                  let newSignature = newSignatures[$0] else { return false }
            return oldSignature != newSignature
        })
        let toRemove = Self.scheduledIdentifiers.subtracting(newIdentifiers)
            .union(changedIdentifiers)
        let toAdd = newIdentifiers.subtracting(Self.scheduledIdentifiers)
            .union(changedIdentifiers)

        // Remove stale notifications
        if !toRemove.isEmpty {
            notificationCenter.removePendingNotifications(
                withIdentifiers: Array(toRemove)
            )
        }

        // Add new notifications
        let calendar = Calendar.current
        for desc in allocated where toAdd.contains(desc.identifier) {
            let components: DateComponents
            if desc.repeats {
                // Repeating: use only time components so it fires every day/week
                if desc.identifier.contains("briefing_today") || desc.identifier.contains("_initial_") {
                    // Daily repeating (briefing today + daily habit): hour + minute only
                    components = calendar.dateComponents([.hour, .minute], from: desc.triggerDate)
                } else {
                    // Weekly repeating (briefing this_week/next_week/within_a_month): weekday + hour + minute
                    components = calendar.dateComponents([.weekday, .hour, .minute], from: desc.triggerDate)
                }
            } else {
                // One-shot: full date components, but skip if trigger is in the past
                if desc.triggerDate < Date() { continue }
                components = calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: desc.triggerDate
                )
            }
            do {
                try await notificationCenter.addNotification(
                    identifier: desc.identifier,
                    title: desc.title,
                    body: enrichBodyWithMemberName(desc, todos: openTodos),
                    triggerDateComponents: components,
                    repeats: desc.repeats,
                    categoryIdentifier: desc.categoryIdentifier,
                    userInfo: desc.userInfo,
                    interruptionLevel: desc.priority.rawValue
                )
            } catch {
                // Silently skip failed notifications — slot may be taken
            }
        }

        Self.scheduledIdentifiers = newIdentifiers
        Self.scheduledSignatures = newSignatures
        #if DEBUG
        finishRescheduleForTesting()
        #endif
    }
    // swiftlint:enable cyclomatic_complexity function_body_length

    // MARK: - AC21: Enrich notification body with child name

    private func enrichBodyWithMemberName(
        _ desc: NotificationDescriptor,
        todos: [Todo]
    ) -> String {
        guard let todoId = desc.userInfo["todoId"],
              let todo = todos.first(where: { $0.id == todoId }),
              let memberId = todo.subjectMemberId,
              let member = members.first(where: { $0.id == memberId }) else {
            return desc.body
        }
        return "[\(member.name)] \(desc.body)"
    }

    private static func descriptorSignature(for desc: NotificationDescriptor) -> String {
        let sortedUserInfo = desc.userInfo
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "&")
        return [
            desc.title,
            desc.body,
            String(desc.triggerDate.timeIntervalSince1970),
            desc.repeats ? "1" : "0",
            String(desc.priority.rawValue),
            desc.categoryIdentifier,
            sortedUserInfo
        ].joined(separator: "|")
    }
}
// swiftlint:enable type_body_length
