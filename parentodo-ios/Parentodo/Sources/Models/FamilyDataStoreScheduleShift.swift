import Foundation

// MARK: - Schedule Shift

private struct ChainShiftPersistenceContext {
    let familyId: String
    let targetTodoId: String
    let offset: DateComponents
    let changed: [Todo]
    let snapshot: [Todo]
    let label: String
    let actorMemberId: String
}

extension FamilyDataStore {
    func applyShiftWithChain(todoId: String, deltaDays: Int) async {
        await applyShiftWithChain(todoId: todoId, offset: DateComponents(day: deltaDays))
    }

    func applyShiftWithChain(todoId: String, offset: DateComponents) async {
        guard let familyId else {
            lastError = "No family is selected."
            return
        }
        guard let target = todos.first(where: { $0.id == todoId }) else {
            lastError = "The selected Todo is no longer available."
            return
        }

        lastError = nil
        let snapshot = todos
        let changed: [Todo]
        do {
            changed = try ScheduleShiftService.shiftWithChain(
                target: target,
                allTodos: todos,
                offset: offset,
                today: Date().isoDateString
            )
        } catch {
            lastError = error.localizedDescription
            return
        }
        guard !changed.isEmpty else {
            lastError = "This Todo is not part of an active guide chain."
            return
        }
        guard let actorMemberId = resolvedActorMemberId() else { return }

        applyOptimistic(changed)
        await persistChainShift(.init(
            familyId: familyId,
            targetTodoId: todoId,
            offset: offset,
            changed: changed,
            snapshot: snapshot,
            label: "applyShiftWithChain",
            actorMemberId: actorMemberId
        ))
    }

    func applyShiftSolo(
        todoId: String,
        newStartDate: String,
        intent: ScheduleShiftService.SoloIntent = .relative
    ) async {
        guard let target = todos.first(where: { $0.id == todoId }) else {
            lastError = "The selected Todo is no longer available."
            return
        }
        let deltaDays: Int
        do {
            deltaDays = try ScheduleShiftService.daysBetween(target.windowStart, newStartDate)
        } catch {
            lastError = error.localizedDescription
            return
        }
        await applyShiftSolo(todoId: todoId, offset: DateComponents(day: deltaDays), intent: intent)
    }

    func applyShiftSolo(
        todoId: String,
        offset: DateComponents,
        intent: ScheduleShiftService.SoloIntent = .relative
    ) async {
        guard let familyId else {
            lastError = "No family is selected."
            return
        }
        guard let target = todos.first(where: { $0.id == todoId }) else {
            lastError = "The selected Todo is no longer available."
            return
        }

        lastError = nil
        let snapshot = todos
        let changed: [Todo]
        do {
            changed = try ScheduleShiftService.shiftSolo(
                target: target,
                allTodos: todos,
                offset: offset,
                intent: intent,
                today: Date().isoDateString
            )
        } catch {
            lastError = error.localizedDescription
            return
        }
        guard !changed.isEmpty else {
            lastError = "This Todo cannot be shifted with the selected mode."
            return
        }
        guard let actorMemberId = resolvedActorMemberId() else { return }

        applyOptimistic(changed)
        await persistChainShift(.init(
            familyId: familyId,
            targetTodoId: todoId,
            offset: offset,
            changed: changed,
            snapshot: snapshot,
            label: "applyShiftSolo",
            actorMemberId: actorMemberId
        ))
    }

    func applyCustomShift(todoId: String, newStartDate: String) async {
        guard let familyId else {
            lastError = "No family is selected."
            return
        }
        guard let target = todos.first(where: { $0.id == todoId }) else {
            lastError = "The selected Todo is no longer available."
            return
        }

        lastError = nil
        let snapshot = todos
        let shifted: Todo
        do {
            shifted = try ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: newStartDate)
        } catch {
            lastError = error.localizedDescription
            return
        }
        let offsetDays: Int
        do {
            offsetDays = try ScheduleShiftService.daysBetween(target.windowStart, shifted.windowStart)
        } catch {
            lastError = error.localizedDescription
            return
        }
        guard let actorMemberId = resolvedActorMemberId() else { return }

        applyOptimistic([shifted])
        await persistChainShift(.init(
            familyId: familyId,
            targetTodoId: todoId,
            offset: DateComponents(day: offsetDays),
            changed: [shifted],
            snapshot: snapshot,
            label: "applyCustomShift",
            actorMemberId: actorMemberId
        ))
    }

    private func applyOptimistic(_ changed: [Todo]) {
        var next = todos
        for shifted in changed {
            if let idx = next.firstIndex(where: { $0.id == shifted.id }) {
                next[idx] = shifted
            }
        }
        todos = next
    }

    private func persistChainShift(_ context: ChainShiftPersistenceContext) async {
        let familyId = context.familyId
        let targetTodoId = context.targetTodoId
        let offset = context.offset
        let changed = context.changed
        let snapshot = context.snapshot
        let label = context.label
        let actorMemberId = context.actorMemberId
        let affectedTodoIds = changed.map(\.id)

        do {
            let committed = try await todoRepo.shiftTodosWithChainCommitted(
                familyId: familyId,
                payload: TodoScheduleShiftPayload(
                    targetTodoId: targetTodoId,
                    offset: offset,
                    affectedTodoIds: affectedTodoIds,
                    actorMemberId: actorMemberId,
                    expectedUpdatedAtByTodoId: Self.updatedAtPreconditions(
                        from: snapshot,
                        todoIds: affectedTodoIds
                    )
                )
            )
            if !applyCommitted(
                committed,
                affectedTodoIds: affectedTodoIds,
                optimistic: changed
            ) {
                rollbackOptimistic(changed, to: snapshot, affectedTodoIds: affectedTodoIds)
            }
        } catch {
            rollbackOptimistic(
                changed,
                to: snapshot,
                affectedTodoIds: affectedTodoIds
            )
            lastError = error.localizedDescription
            CrashLogger.debugLog("[FamilyDataStore] \(label) error: \(error)")
        }
    }

    @discardableResult
    private func applyCommitted(
        _ committed: [Todo],
        affectedTodoIds: [String],
        optimistic: [Todo]
    ) -> Bool {
        let committedById = Dictionary(uniqueKeysWithValues: committed.map { ($0.id, $0) })
        guard committed.count == affectedTodoIds.count,
              Set(committedById.keys) == Set(affectedTodoIds) else {
            lastError = "The server returned an incomplete Todo update."
            return false
        }

        let optimisticById = Dictionary(uniqueKeysWithValues: optimistic.map { ($0.id, $0) })
        for index in todos.indices {
            let id = todos[index].id
            guard let committed = committedById[id],
                  todos[index] == optimisticById[id] else {
                continue
            }
            todos[index] = committed
        }
        return true
    }
    private func rollbackOptimistic(
        _ optimistic: [Todo],
        to snapshot: [Todo],
        affectedTodoIds: [String]
    ) {
        let optimisticById = Dictionary(uniqueKeysWithValues: optimistic.map { ($0.id, $0) })
        let snapshotById = Dictionary(uniqueKeysWithValues: snapshot.map { ($0.id, $0) })
        for index in todos.indices where affectedTodoIds.contains(todos[index].id) {
            let id = todos[index].id
            guard todos[index] == optimisticById[id], let prior = snapshotById[id] else { continue }
            todos[index] = prior
        }
    }

    private func resolvedActorMemberId() -> String? {
        do {
            return try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }
    private static func updatedAtPreconditions(from todos: [Todo], todoIds: [String]) -> [String: Date] {
        let todoIdSet = Set(todoIds)
        return Dictionary(uniqueKeysWithValues: todos.compactMap { todo in
            guard todoIdSet.contains(todo.id), let updatedAt = todo.updatedAt else { return nil }
            return (todo.id, updatedAt)
        })
    }
}
