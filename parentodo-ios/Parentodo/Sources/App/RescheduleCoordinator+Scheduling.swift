import Foundation

struct RescheduleCoordinatorContext {
    let now: Date
    let sessionGeneration: UUID
    let familyId: String?
    let userId: String?
    let openTodos: [Todo]
    let members: [FamilyMemberInfo]
    let briefingConfig: BriefingConfig
    let habitStreaks: [String: HabitStreak]

    @MainActor
    init(coordinator: RescheduleCoordinator, now: Date) {
        self.now = now
        sessionGeneration = RescheduleCoordinator.sessionGeneration
        familyId = coordinator.session?.familyId
        userId = coordinator.session?.userId
        openTodos = coordinator.todos.filter { $0.status.isActive }
        members = coordinator.members
        briefingConfig = coordinator.briefingConfig
        habitStreaks = coordinator.habitStreaks
    }
}

private struct RescheduleTracks {
    var individual: [Todo]
    var briefing: [Todo]
    var promoted: [(todo: Todo, promotion: PromotionResult)]
}

private struct RescheduleDescriptorGroups {
    var fixed: [NotificationDescriptor]
    var dynamic: [NotificationDescriptor]
}

extension RescheduleCoordinator {

    func performReschedule(now: Date? = nil) async {
        #if DEBUG
        defer { finishRescheduleForTesting() }
        #endif
        let generation = Self.sessionGeneration
        removePreviousLaunchNotificationsIfNeeded()
        guard await permissionAllowsScheduling() else { return }

        await reconcile(startedIn: generation, now: now)
        // A refusal that lands during the pass must not leave its adds claimed.
        _ = await permissionAllowsScheduling()
        Self.logger.debug("pass done, claims: \(Self.scheduledIdentifiers.sorted(), privacy: .public)")
    }

    /// The pass's plan, read when the pass reaches the head of the reconciliation chain, so it
    /// sees the Todos and the time of that moment and not those of the pass's start.
    func allocatedNotifications(now: Date?) -> (RescheduleCoordinatorContext, [NotificationDescriptor]) {
        let context = RescheduleCoordinatorContext(coordinator: self, now: now ?? clock.now())
        let descriptorGroups = notificationDescriptors(for: context)
        let allocated = SlotAllocator.allocate(
            fixed: descriptorGroups.fixed,
            dynamic: descriptorGroups.dynamic
        )
        return (context, allocated)
    }

    private func removePreviousLaunchNotificationsIfNeeded() {
        guard !Self.processLaunchCleanupDone else { return }
        Self.logger.debug("launch wipe clears the pending queue")
        notificationCenter.removeAllPendingNotifications()
        Self.processLaunchCleanupDone = true
    }

    private func notificationDescriptors(
        for context: RescheduleCoordinatorContext
    ) -> RescheduleDescriptorGroups {
        let tracks = Self.classifiedTracks(for: context)
        let habits = tracks.individual.filter { $0.taskType == .dailyRecurringHabit }
        let habitDescriptors = Self.habitDescriptors(for: habits, context: context)
        let briefingDescriptors = Self.briefingDescriptors(for: tracks.briefing, context: context)

        var fixed = habitDescriptors.fixed
        fixed.append(contentsOf: briefingDescriptors.fixed)
        var dynamic = Self.hardLegalDescriptors(for: tracks.individual, context: context)
        dynamic.append(contentsOf: tracks.promoted.flatMap {
            PromotedTodoScheduler.schedule(for: $0.todo, promotion: $0.promotion)
        })
        dynamic.append(contentsOf: habitDescriptors.dynamic)
        dynamic.append(contentsOf: briefingDescriptors.dynamic)
        return RescheduleDescriptorGroups(fixed: fixed, dynamic: dynamic)
    }

    private static func classifiedTracks(
        for context: RescheduleCoordinatorContext
    ) -> RescheduleTracks {
        context.openTodos.reduce(
            into: RescheduleTracks(individual: [], briefing: [], promoted: [])
        ) { tracks, todo in
            if let promotion = PromotionEngine.checkAutoPromotion(todo: todo, today: context.now) {
                tracks.promoted.append((todo, promotion))
            } else if TrackClassifier.classify(todo: todo) == .track1Individual {
                tracks.individual.append(todo)
            } else {
                tracks.briefing.append(todo)
            }
        }
    }

    private static func hardLegalDescriptors(
        for todos: [Todo],
        context: RescheduleCoordinatorContext
    ) -> [NotificationDescriptor] {
        todos
            .filter { $0.taskType == .hardLegalDeadline }
            .flatMap { HardLegalScheduler.schedule(for: $0, now: context.now) }
    }

    private static func habitDescriptors(
        for todos: [Todo],
        context: RescheduleCoordinatorContext
    ) -> RescheduleDescriptorGroups {
        let initial = habitInitialDescriptors(for: todos, context: context)
        let followUps = todos.flatMap { habitFollowUpDescriptors(for: $0, context: context) }
        return RescheduleDescriptorGroups(fixed: initial, dynamic: followUps)
    }

    private static func habitInitialDescriptors(
        for todos: [Todo],
        context: RescheduleCoordinatorContext
    ) -> [NotificationDescriptor] {
        DailyHabitScheduler.initialDescriptors(for: todos, now: context.now).map { descriptor in
            guard let todoId = descriptor.userInfo[NotificationUserInfoKey.todoId],
                  let suggestion = context.habitStreaks[todoId]?.missRecoverySuggestion else {
                return descriptor
            }
            return Self.descriptor(replacingBodyOf: descriptor, with: suggestion)
        }
    }

    private static func habitFollowUpDescriptors(
        for todo: Todo,
        context: RescheduleCoordinatorContext
    ) -> [NotificationDescriptor] {
        let streak = context.habitStreaks[todo.id]
        guard streak?.shouldCooldown != true else { return [] }

        let descriptors = DailyHabitScheduler.followUpDescriptors(
            for: todo,
            forDate: context.now,
            now: context.now
        )
        guard let suggestion = streak?.missRecoverySuggestion else { return descriptors }
        return descriptors.map { Self.descriptor(replacingBodyOf: $0, with: suggestion) }
    }

    private static func briefingDescriptors(
        for todos: [Todo],
        context: RescheduleCoordinatorContext
    ) -> RescheduleDescriptorGroups {
        let descriptors = BriefingScheduler.descriptors(
            track2Todos: todos,
            today: context.now,
            briefingConfig: context.briefingConfig
        )
        return RescheduleDescriptorGroups(fixed: descriptors, dynamic: [])
    }

    private static func descriptor(
        replacingBodyOf descriptor: NotificationDescriptor,
        with body: String
    ) -> NotificationDescriptor {
        NotificationDescriptor(
            identifier: descriptor.identifier,
            title: descriptor.title,
            body: body,
            triggerDate: descriptor.triggerDate,
            cadence: descriptor.cadence,
            priority: descriptor.priority,
            categoryIdentifier: descriptor.categoryIdentifier,
            userInfo: descriptor.userInfo
        )
    }
}
