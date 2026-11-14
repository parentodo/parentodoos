import Foundation

// MARK: - Schedule Shift

private struct ChainShiftPersistenceContext {
    let familyId: String
    let targetTodoId: String
    let offset: DateComponents
    let mode: TodoShiftMode
    let rollback: [TodoRollbackToken]
    let context: FamilyMutationContext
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
        let anchorDates = scheduleAnchorDates(for: todos)
        let changed: [Todo]
        do {
            changed = try ScheduleShiftService.shiftWithChain(
                target: target,
                allTodos: todos,
                offset: offset,
                anchorDates: anchorDates,
                today: Date().isoDateString
            )
        } catch {
            lastError = error.localizedDescription
            return
        }
        if let message = shiftPreconditionError(
            for: changed,
            anchorDates: anchorDates,
            emptyMessage: "This Todo is not part of an active guide chain."
        ) {
            lastError = message
            return
        }
        await commitShift(
            changed: changed,
            familyId: familyId,
            targetTodoId: todoId,
            offset: offset,
            mode: .chain
        )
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
        let anchorDates = scheduleAnchorDates(for: todos)
        let changed: [Todo]
        do {
            changed = try ScheduleShiftService.shiftSolo(
                target: target,
                allTodos: todos,
                offset: offset,
                intent: intent,
                anchorDates: anchorDates,
                today: Date().isoDateString
            )
        } catch {
            lastError = error.localizedDescription
            return
        }
        if let message = shiftPreconditionError(
            for: changed,
            anchorDates: anchorDates,
            emptyMessage: "This Todo cannot be shifted with the selected mode."
        ) {
            lastError = message
            return
        }
        await commitShift(
            changed: changed,
            familyId: familyId,
            targetTodoId: todoId,
            offset: offset,
            mode: intent == .pinned ? .soloPinned : .soloRelative
        )
    }

    func applyCustomShift(todoId: String, newStartDate: String) async {
        guard let plan = customShiftPlan(todoId: todoId, newStartDate: newStartDate) else { return }
        let rollback = applyOptimistic([plan.shifted])
        await persistChainShift(.init(
            familyId: plan.familyId,
            targetTodoId: todoId,
            offset: DateComponents(day: plan.offsetDays),
            mode: .soloPinned,
            rollback: rollback,
            context: mutationContext,
            label: "applyCustomShift",
            actorMemberId: plan.actorMemberId
        ))
    }

    private struct CustomShiftPlan {
        let familyId: String
        let shifted: Todo
        let offsetDays: Int
        let actorMemberId: String
    }

    private func customShiftPlan(todoId: String, newStartDate: String) -> CustomShiftPlan? {
        guard requireCommittedCustomTodo(todoId) else { return nil }
        guard let familyId else {
            lastError = "No family is selected."
            return nil
        }
        guard let target = todos.first(where: { $0.id == todoId }) else {
            lastError = "The selected Todo is no longer available."
            return nil
        }

        lastError = nil
        guard let shifted = shiftedCustomTodo(target: target, newStartDate: newStartDate) else { return nil }
        guard let actorMemberId = resolvedActorMemberId(),
              requireMutationReadiness(for: [todoId]) else { return nil }
        return CustomShiftPlan(
            familyId: familyId,
            shifted: shifted.todo,
            offsetDays: shifted.offsetDays,
            actorMemberId: actorMemberId
        )
    }

    private func shiftedCustomTodo(target: Todo, newStartDate: String) -> (todo: Todo, offsetDays: Int)? {
        do {
            let shifted = try ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: newStartDate)
            let offsetDays = try ScheduleShiftService.daysBetween(target.windowStart, shifted.windowStart)
            return (shifted, offsetDays)
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func applyOptimistic(_ changed: [Todo]) -> [TodoRollbackToken] {
        changed.compactMap { optimistic in
            guard let previous = todos.first(where: { $0.id == optimistic.id }) else { return nil }
            return applyOptimisticTodoMutation(previous: previous, optimistic: optimistic)
        }
    }

    private func persistChainShift(_ context: ChainShiftPersistenceContext) async {
        let familyId = context.familyId
        let targetTodoId = context.targetTodoId
        let offset = context.offset
        let mode = context.mode
        let rollback = context.rollback
        let snapshot = rollback.map(\.previous)
        let label = context.label
        let actorMemberId = context.actorMemberId
        let affectedTodoIds = rollback.map(\.todoId)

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
                    ),
                    mode: mode
                )
            )
            guard mutationContext == context.context else { return }
            if !applyCommitted(committed, rollback: rollback) {
                rollback.forEach { rollbackTodoMutation($0) }
            }
            rollback.forEach { finishTodoMutation($0) }
        } catch {
            guard mutationContext == context.context else { return }
            rollback.forEach { failTodoMutation($0, error: error) }
            CrashLogger.debugLog("[FamilyDataStore] \(label) error: \(error)")
        }
    }

    @discardableResult
    private func applyCommitted(
        _ committed: [Todo],
        rollback: [TodoRollbackToken]
    ) -> Bool {
        let affectedTodoIds = rollback.map(\.todoId)
        let committedById = Dictionary(uniqueKeysWithValues: committed.map { ($0.id, $0) })
        guard committed.count == affectedTodoIds.count,
              Set(committedById.keys) == Set(affectedTodoIds) else {
            lastError = "The server returned an incomplete Todo update."
            return false
        }

        for token in rollback {
            guard ownsTodoMutationResult(token),
                  let index = todos.firstIndex(where: { $0.id == token.todoId }),
                  (ownsTodoMutation(token) && todos[index] == token.optimistic)
                    || todos[index] == token.previous,
                  let committed = committedById[token.todoId] else { continue }
            finishTodoMutation(token)
            todos[index] = committed
        }
        return true
    }

    private func resolvedActorMemberId() -> String? {
        do {
            return try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func shiftPreconditionError(
        for changed: [Todo],
        anchorDates: [String: Date],
        emptyMessage: String
    ) -> String? {
        if changed.isEmpty { return emptyMessage }
        if !ScheduleShiftService.missingAnchorTodoIds(in: changed, anchorDates: anchorDates).isEmpty {
            return "This Guide Todo is missing its Member anchor and cannot be shifted."
        }
        return nil
    }

    private func commitShift(
        changed: [Todo],
        familyId: String,
        targetTodoId: String,
        offset: DateComponents,
        mode: TodoShiftMode
    ) async {
        let label = mode == .chain ? "applyShiftWithChain" : "applyShiftSolo"
        guard let actorMemberId = resolvedActorMemberId(),
              requireMutationReadiness(for: changed.map(\.id)) else { return }
        let rollback = applyOptimistic(changed)
        await persistChainShift(.init(
            familyId: familyId,
            targetTodoId: targetTodoId,
            offset: offset,
            mode: mode,
            rollback: rollback,
            context: mutationContext,
            label: label,
            actorMemberId: actorMemberId
        ))
    }

    private static func updatedAtPreconditions(from todos: [Todo], todoIds: [String]) -> [String: Date] {
        let todoIdSet = Set(todoIds)
        return Dictionary(uniqueKeysWithValues: todos.compactMap { todo in
            guard todoIdSet.contains(todo.id), let updatedAt = todo.updatedAt else { return nil }
            return (todo.id, updatedAt)
        })
    }
}
