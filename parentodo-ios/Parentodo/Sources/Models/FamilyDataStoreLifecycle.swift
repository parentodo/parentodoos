import Foundation

enum FamilyDataStoreLifecycleError: LocalizedError, Equatable {
    case familyUnavailable
    case guideUpgradeUnavailable
    case memberUnavailable

    var errorDescription: String? {
        switch self {
        case .familyUnavailable:
            return "Family not loaded. Please try again."
        case .guideUpgradeUnavailable:
            return "This Guide upgrade is no longer available."
        case .memberUnavailable:
            return "The selected family member is no longer available."
        }
    }
}

// MARK: - Todo lifecycle UI actions

extension FamilyDataStore {
    func archiveTodo(_ id: String) {
        runLifecycleMutation(
            id,
            logName: "archiveTodo",
            transition: { service, todo, actor, now, _ in
                try service.archive(todo: todo, actorMemberId: actor, now: now)
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.archiveTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    func softDeleteTodo(_ id: String) {
        runLifecycleMutation(
            id,
            logName: "softDeleteTodo",
            transition: { service, todo, actor, now, protected in
                try service.softDelete(
                    todo: todo,
                    actorMemberId: actor,
                    now: now,
                    archivedMemberProtected: protected
                )
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.softDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    func restoreTodo(_ id: String) {
        runLifecycleMutation(
            id,
            logName: "restoreTodo",
            transition: { service, todo, actor, now, protected in
                try service.restore(
                    todo: todo,
                    actorMemberId: actor,
                    now: now,
                    archivedMemberProtected: protected
                )
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.restoreTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    func undoDeleteTodo(_ id: String) {
        runLifecycleMutation(
            id,
            logName: "undoDeleteTodo",
            transition: { service, todo, actor, now, protected in
                try service.undoDelete(
                    todo: todo,
                    actorMemberId: actor,
                    now: now,
                    archivedMemberProtected: protected
                )
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.undoDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    func permanentlyDeleteTodo(_ id: String, now: Date = Date()) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

        lastError = nil
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
            let todo = todos[index]
            let archivedMemberProtected = todo.subjectMemberId.map { memberId in
                members.first { $0.id == memberId }?.isArchived == true
            } ?? false
            let isEligible = try TodoStatusTransitionService().isPurgeEligible(
                todo: todo,
                now: now,
                archivedMemberProtected: archivedMemberProtected
            )
            guard isEligible else {
                lastError = "Permanent delete is available after the undo window ends."
                return
            }
        } catch {
            lastError = error.localizedDescription
            return
        }

        let removedTodo = todos.remove(at: index)
        Task {
            do {
                try await todoRepo.permanentlyDeleteTodo(
                    familyId: familyId,
                    todoId: id,
                    actorMemberId: actorMemberId
                )
            } catch {
                if !todos.contains(where: { $0.id == id }) {
                    todos.append(removedTodo)
                }
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] permanentlyDeleteTodo error: \(error)")
            }
        }
    }

    private func runLifecycleMutation(
        _ id: String,
        logName: String,
        transition: (
            TodoStatusTransitionService,
            Todo,
            String,
            Date,
            Bool
        ) throws -> TodoLifecycleTransition,
        persist: @escaping (TodoRepositoryProtocol, String, String, String) async throws -> Void
    ) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

        lastError = nil
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return
        }

        let previousTodo = todos[index]
        let lifecycleTransition: TodoLifecycleTransition
        do {
            let archivedMemberProtected = isArchivedMemberProtected(previousTodo)
            lifecycleTransition = try transition(
                TodoStatusTransitionService(),
                previousTodo,
                actorMemberId,
                Date(),
                archivedMemberProtected
            )
        } catch {
            lastError = error.localizedDescription
            return
        }
        todos[index] = lifecycleTransition.todo

        Task {
            do {
                try await persist(todoRepo, familyId, id, actorMemberId)
            } catch {
                if let currentIndex = todos.firstIndex(where: { $0.id == id }),
                   todos[currentIndex] == lifecycleTransition.todo {
                    todos[currentIndex] = previousTodo
                }
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] \(logName) error: \(error)")
            }
        }
    }

    private func isArchivedMemberProtected(_ todo: Todo) -> Bool {
        guard let memberId = todo.subjectMemberId else { return false }
        return members.first { $0.id == memberId }?.isArchived == true
    }
}

// MARK: - Guide/member lifecycle UI actions

extension FamilyDataStore {

    func unsubscribeGuide(_ guide: GuideRecord) async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        let unsubscribedAt = Date()
        try await todoRepo.unsubscribeGuide(familyId: familyId, guide: guide)
        activeGuides = activeGuides.map {
            $0.id == guide.id
                ? $0.lifecycleCopy(unsubscribedAt: unsubscribedAt, clearsPendingUpgrade: true)
                : $0
        }
    }

    func approveGuideUpgrade(_ guide: GuideRecord) async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        guard let version = guide.pendingUpgradeTo else {
            throw FamilyDataStoreLifecycleError.guideUpgradeUnavailable
        }
        try await todoRepo.approveGuideUpgrade(familyId: familyId, guide: guide, toVersion: version)
        activeGuides = activeGuides.map {
            $0.id == guide.id
                ? $0.lifecycleCopy(guideVersion: version, clearsPendingUpgrade: true)
                : $0
        }
    }

    func archiveMember(memberId: String, by userId: String, reason: String = "memberArchived") async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        let archivedAt = Date()
        let actorMemberId = try actorMemberId(for: userId)
        let related = todos.filter { $0.subjectMemberId == memberId && $0.status.isActive }
        let service = TodoStatusTransitionService()
        let archivedTodos = try related.map {
            (id: $0.id, todo: try service.archive(todo: $0, actorMemberId: actorMemberId, now: archivedAt).todo)
        }

        try await familyRepo.archiveMember(familyId: familyId, memberId: memberId, userId: userId, reason: reason)

        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: archivedAt, archivedBy: userId) : $0
        }
        for index in todos.indices
        where todos[index].subjectMemberId == memberId && todos[index].status.isActive {
            if let archived = archivedTodos.first(where: { $0.id == todos[index].id })?.todo {
                todos[index] = archived
            }
        }
    }

    func restoreMember(memberId: String, restoreTodos: Bool) async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        guard let member = members.first(where: { $0.id == memberId }) else {
            throw FamilyDataStoreLifecycleError.memberUnavailable
        }
        try await familyRepo.restoreMember(
            familyId: familyId,
            memberId: memberId,
            restoreTodos: restoreTodos,
            expectedMemberRevision: member.revision
        )
        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: nil, archivedBy: nil) : $0
        }
    }

    func departParent(memberId: String, userId: String) async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        try await familyRepo.departParent(
            familyId: familyId,
            memberId: memberId,
            userId: userId
        )
        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: Date(), archivedBy: userId) : $0
        }
        if members.filter({ $0.isParent && !$0.isArchived }).isEmpty {
            self.familyId = nil
        }
    }
}

private extension GuideRecord {
    func lifecycleCopy(
        guideVersion: Int? = nil,
        unsubscribedAt: Date? = nil,
        clearsPendingUpgrade: Bool = false
    ) -> GuideRecord {
        GuideRecord(
            id: id,
            sourceGuideId: sourceGuideId,
            anchorType: anchorType,
            guideVersion: guideVersion ?? self.guideVersion,
            createdAt: createdAt,
            updatedAt: Date(),
            unsubscribedAt: unsubscribedAt ?? self.unsubscribedAt,
            pendingUpgradeTo: clearsPendingUpgrade ? nil : self.pendingUpgradeTo,
            subscriptions: guideSubscriptions.map { subscription in
                GuideSubscription(
                    id: subscription.id,
                    guideId: subscription.guideId,
                    subjectKind: subscription.subjectKind,
                    subjectMemberId: subscription.subjectMemberId,
                    anchorRef: subscription.anchorRef,
                    guideVersion: guideVersion ?? subscription.guideVersion,
                    startedAt: subscription.startedAt,
                    unsubscribedAt: unsubscribedAt ?? subscription.unsubscribedAt,
                    pendingUpgradeTo: clearsPendingUpgrade ? nil : subscription.pendingUpgradeTo,
                    approvedAt: guideVersion == nil ? subscription.approvedAt : Date()
                )
            }
        )
    }
}

private extension FamilyMemberInfo {
    func lifecycleCopy(archivedAt: Date?, archivedBy: String?) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: name,
            role: role,
            gender: gender,
            isBorn: isBorn,
            birthDate: birthDate,
            anchors: anchors,
            archivedAt: archivedAt,
            archivedBy: archivedBy,
            deletedAt: deletedAt,
            scheduledHardDeleteAt: scheduledHardDeleteAt,
            userId: userId,
            revision: revision
        )
    }
}

extension FamilyDataStore {
    func completedCount(for period: StatusPeriod) -> Int {
        filteredTodos(for: period).filter { $0.status == .done }.count
    }

    func totalCount(for period: StatusPeriod) -> Int {
        filteredTodos(for: period).filter { !$0.status.isRemoved }.count
    }

    func deletedCount(for period: StatusPeriod) -> Int {
        filteredTodos(for: period).filter(\.status.isRemoved).count
    }

    func completionRatio(for period: StatusPeriod) -> Double {
        let total = totalCount(for: period)
        guard total > 0 else { return 0 }
        return Double(completedCount(for: period)) / Double(total)
    }

    func completionPercentage(for period: StatusPeriod) -> Int {
        let total = totalCount(for: period)
        guard total > 0 else { return 0 }
        return completedCount(for: period) * 100 / total
    }

    func todosFor(_ category: TimeCategory) -> [Todo] {
        applyHomeFilters(to: groupedTodos[category] ?? [])
    }

    var rescheduleItems: [Todo] {
        applyHomeFilters(to: Self.overduePendingTodos(from: todos, today: Date().isoDateString))
    }

    static func overduePendingTodos(from todos: [Todo], today: String) -> [Todo] {
        OverduePendingTodoQuery(today: today).apply(to: todos)
    }

    func filteredTodos(for period: StatusPeriod) -> [Todo] {
        let calendar = Calendar.current
        let now = Date()
        switch period {
        case .all:
            return todos
        case .thisYear:
            let prefix = String(format: "%04d", calendar.component(.year, from: now))
            return todos.filter { $0.windowStart.hasPrefix(prefix) }
        case .thisMonth:
            let prefix = String(
                format: "%04d-%02d",
                calendar.component(.year, from: now),
                calendar.component(.month, from: now)
            )
            return todos.filter { $0.windowStart.hasPrefix(prefix) }
        case .thisWeek:
            let today = calendar.startOfDay(for: now)
            guard let weekStart = calendar.date(byAdding: .day, value: -6, to: today) else {
                return []
            }
            let start = Self.isoDateString(from: weekStart)
            let end = Self.isoDateString(from: today)
            return todos.filter { $0.windowStart >= start && $0.windowStart <= end }
        }
    }

    private static func isoDateString(from date: Date) -> String {
        let calendar = Calendar.current
        return String(
            format: "%04d-%02d-%02d",
            calendar.component(.year, from: date),
            calendar.component(.month, from: date),
            calendar.component(.day, from: date)
        )
    }
}
