import Foundation

enum FamilyDataStoreLifecycleError: LocalizedError, Equatable {
    case familyUnavailable
    case guideUpgradeUnavailable
    case memberUnavailable

    var errorDescription: String? {
        switch self {
        case .familyUnavailable:
            return ErrorText.familyNotLoaded
        case .guideUpgradeUnavailable:
            return ErrorText.guideUpgradeUnavailable
        case .memberUnavailable:
            return ErrorText.memberUnavailable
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
                    archivedMemberProtected: protected,
                    anchor: self.restoreAnchorDates(for: [todo])[todo.id]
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
                    archivedMemberProtected: protected,
                    anchor: self.restoreAnchorDates(for: [todo])[todo.id]
                )
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.undoDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    @discardableResult
    func permanentlyDeleteTodo(_ id: String, now: Date = Date()) -> Task<Void, Never>? {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return nil }

        lastError = nil
        guard requireMutationReadiness(for: [id]) else { return nil }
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
                publishMutationFailure(ErrorText.permanentDeleteUndoWindow)
                return nil
            }
        } catch {
            publishMutationFailure(error)
            return nil
        }

        let removedTodo = todos.remove(at: index)
        return persistPermanentDelete(removedTodo, familyId: familyId, actorMemberId: actorMemberId)
    }

    private func persistPermanentDelete(
        _ removedTodo: Todo, familyId: String, actorMemberId: String
    ) -> Task<Void, Never> {
        let id = removedTodo.id
        let context = mutationContext
        let revision = UUID()
        permanentDeleteOwners[id] = revision
        return Task {
            defer {
                if permanentDeleteOwners[id] == revision { permanentDeleteOwners.removeValue(forKey: id) }
            }
            guard mutationContext == context else { return }
            do {
                try await todoRepo.permanentlyDeleteTodo(
                    familyId: familyId,
                    todoId: id,
                    actorMemberId: actorMemberId
                )
            } catch {
                guard mutationContext == context else { return }
                if permanentDeleteOwners[id] == revision, !todos.contains(where: { $0.id == id }) {
                    todos.append(removedTodo)
                }
                publishMutationFailure(error)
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
        guard requireCommittedCustomTodo(id) else { return }
        guard requireMutationReadiness(for: [id]) else { return }
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
        } catch {
            publishMutationFailure(error)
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
            publishMutationFailure(error)
            return
        }
        let rollback = applyOptimisticTodoMutation(previous: previousTodo, optimistic: lifecycleTransition.todo)
        persistLifecycleMutation(
            rollback, familyId: familyId, actorMemberId: actorMemberId, logName: logName, persist: persist
        )
    }

    private func persistLifecycleMutation(
        _ rollback: TodoRollbackToken,
        familyId: String,
        actorMemberId: String,
        logName: String,
        persist: @escaping (TodoRepositoryProtocol, String, String, String) async throws -> Void
    ) {
        Task {
            guard mutationContext == rollback.context else { return }
            do {
                try await persist(todoRepo, familyId, rollback.todoId, actorMemberId)
                finishTodoMutation(rollback)
            } catch {
                failTodoMutation(rollback, error: error)
                CrashLogger.debugLog("[FamilyDataStore] \(logName) error: \(error)")
            }
        }
    }

    private func isArchivedMemberProtected(_ todo: Todo) -> Bool {
        guard let memberId = todo.subjectMemberId else { return false }
        return members.first { $0.id == memberId }?.isArchived == true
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
        archivedTodos(in: period).count
    }

    func completionPercentage(for period: StatusPeriod) -> Int {
        StatusSummary.percent(completed: completedCount(for: period), of: totalCount(for: period))
    }

    func todosFor(_ category: TimeCategory) -> [Todo] {
        applyHomeFilters(to: groupedTodos[category] ?? [])
    }

    var rescheduleItems: [Todo] {
        applyHomeFilters(to: Self.overduePendingTodos(from: todos, today: Date().isoDateString))
    }

    var visibleHomeCategories: [TimeCategory] {
        let visible = TimeCategory.allCases.filter { $0 != .reschedule && !hiddenHomeCategories.contains($0) }
        let saved = PreferenceStore.homeCategoryOrder() ?? []
        guard !saved.isEmpty else { return visible }
        let rank = Dictionary(saved.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return visible.sorted { (rank[$0.rawValue] ?? Int.max) < (rank[$1.rawValue] ?? Int.max) }
    }

    nonisolated static let homeCategoryOrderKey = PreferenceStore.homeCategoryOrderKey

    static let hiddenHomeCategoriesKey = PreferenceStore.hiddenHomeCategoriesKey

    static func loadHiddenHomeCategories() -> Set<TimeCategory> {
        let raw = PreferenceStore.hiddenHomeCategories()
        return Set(raw.compactMap(TimeCategory.init(rawValue:)))
    }

    var hasVisibleHomeTodos: Bool {
        if !rescheduleItems.isEmpty {
            return true
        }
        return visibleHomeCategories.contains { !todosFor($0).isEmpty }
    }

    var archivedTodos: [Todo] {
        archivedTodos(in: .all)
    }

    /// The archived Todos a Status period counts, ordered by title.
    func archivedTodos(in period: StatusPeriod) -> [Todo] {
        filteredTodos(for: period)
            .filter(\.status.isRemoved)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func overduePendingTodos(from todos: [Todo], today: String) -> [Todo] {
        OverduePendingTodoQuery(today: today).apply(to: todos)
    }

    func filteredTodos(for period: StatusPeriod, calendar device: Calendar = .current, now: Date = Date()) -> [Todo] {
        let calendar = Calendar.gregorian(matching: device)
        switch period {
        case .all:
            return todos
        case .thisYear:
            let prefix = String(format: "%04d", calendar.component(.year, from: now))
            return todos.filter { periodDate(for: $0).hasPrefix(prefix) }
        case .thisMonth:
            let prefix = String(
                format: "%04d-%02d",
                calendar.component(.year, from: now),
                calendar.component(.month, from: now)
            )
            return todos.filter { periodDate(for: $0).hasPrefix(prefix) }
        case .thisWeek:
            guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
                  let weekEnd = calendar.date(byAdding: .day, value: 6, to: weekStart) else {
                return []
            }
            let start = Self.isoDateString(from: weekStart, calendar: calendar)
            let end = Self.isoDateString(from: weekEnd, calendar: calendar)
            return todos.filter { (start...end).contains(periodDate(for: $0)) }
        }
    }

    /// A recorded completion counts on its `occurredOn`, a plan on its window start
    /// (`effective_date` in docs/data-model-decisions.md). Record-only: the window never moves.
    private func periodDate(for todo: Todo) -> String {
        todo.status == .done ? todo.occurredOn ?? todo.windowStart : todo.windowStart
    }

    private static func isoDateString(from date: Date, calendar: Calendar) -> String {
        String(
            format: "%04d-%02d-%02d",
            calendar.component(.year, from: date),
            calendar.component(.month, from: date),
            calendar.component(.day, from: date)
        )
    }
}
