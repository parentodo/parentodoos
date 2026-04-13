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

    // MARK: - Private

    private var debounceTask: Task<Void, Never>?
    private let notificationCenter: NotificationScheduling

    /// Tracks which notification IDs are currently scheduled (for diff-based reconciliation)
    private var scheduledIdentifiers: Set<String> = []

    // MARK: - Init

    init(notificationCenter: NotificationScheduling) {
        self.notificationCenter = notificationCenter
    }

    // MARK: - AC16: Debounced Reschedule

    func schedulePendingReschedule() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(2))
            } catch { return }
            guard let self, !Task.isCancelled else { return }
            await self.performReschedule()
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

    // MARK: - Core Scheduling Engine

    private func performReschedule() async {
        let now = Date()
        let openTodos = todos.filter { $0.status == .open }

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
        )
        fixedDescriptors.append(contentsOf: habitInitials)

        for todo in habitTodos {
            let followUps = DailyHabitScheduler.followUpDescriptors(
                for: todo, forDate: now, now: now
            )
            dynamicDescriptors.append(contentsOf: followUps)
        }

        // Track 2: Briefing → fixed (repeating window notifications)
        let briefingDescs = BriefingScheduler.descriptors(
            track2Todos: track2Todos, today: now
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
        let toRemove = scheduledIdentifiers.subtracting(newIdentifiers)
        let toAdd = newIdentifiers.subtracting(scheduledIdentifiers)

        // Remove stale notifications
        if !toRemove.isEmpty {
            notificationCenter.removePendingNotifications(
                withIdentifiers: Array(toRemove)
            )
        }

        // Add new notifications
        let calendar = Calendar.current
        for desc in allocated where toAdd.contains(desc.identifier) {
            let components = calendar.dateComponents(
                [.year, .month, .day, .hour, .minute, .weekday],
                from: desc.triggerDate
            )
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

        scheduledIdentifiers = newIdentifiers
    }

    // MARK: - AC21: Enrich notification body with child name

    private func enrichBodyWithMemberName(
        _ desc: NotificationDescriptor,
        todos: [Todo]
    ) -> String {
        guard let todoId = desc.userInfo["todoId"],
              let todo = todos.first(where: { $0.id == todoId }),
              let member = members.first(where: {
                  $0.id == todo.assignedMemberId
              }) else {
            return desc.body
        }
        return "[\(member.name)] \(desc.body)"
    }
}
