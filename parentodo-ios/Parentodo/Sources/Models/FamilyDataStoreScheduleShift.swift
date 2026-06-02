import Foundation

// MARK: - Schedule Shift

extension FamilyDataStore {
    func applyShiftWithChain(todoId: String, deltaDays: Int) async {
        await applyShiftWithChain(todoId: todoId, offset: DateComponents(day: deltaDays))
    }

    func applyShiftWithChain(todoId: String, offset: DateComponents) async {
        guard let familyId else { return }
        guard let target = todos.first(where: { $0.id == todoId }) else { return }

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
        guard !changed.isEmpty else { return }
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return
        }

        applyOptimistic(changed)
        persistChainShift(
            familyId: familyId,
            targetTodoId: todoId,
            offset: offset,
            changed: changed,
            snapshot: snapshot,
            label: "applyShiftWithChain",
            actorMemberId: actorMemberId
        )
    }

    func applyShiftSolo(
        todoId: String,
        newStartDate: String,
        intent: ScheduleShiftService.SoloIntent = .relative
    ) async {
        guard let target = todos.first(where: { $0.id == todoId }) else { return }
        let deltaDays = ScheduleShiftService.daysBetween(target.windowStart, newStartDate)
        await applyShiftSolo(todoId: todoId, offset: DateComponents(day: deltaDays), intent: intent)
    }

    func applyShiftSolo(
        todoId: String,
        offset: DateComponents,
        intent: ScheduleShiftService.SoloIntent = .relative
    ) async {
        guard let familyId else { return }
        guard let target = todos.first(where: { $0.id == todoId }) else { return }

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
        guard !changed.isEmpty else { return }
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return
        }

        applyOptimistic(changed)
        persistShift(
            familyId: familyId,
            changed: changed,
            snapshot: snapshot,
            label: "applyShiftSolo",
            actorMemberId: actorMemberId
        )
    }

    func applyCustomShift(todoId: String, newStartDate: String) async {
        guard let familyId else { return }
        guard let target = todos.first(where: { $0.id == todoId }) else { return }

        lastError = nil
        let snapshot = todos
        let shifted: Todo
        do {
            shifted = try ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: newStartDate)
        } catch {
            lastError = error.localizedDescription
            return
        }
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return
        }

        applyOptimistic([shifted])
        persistShift(
            familyId: familyId,
            changed: [shifted],
            snapshot: snapshot,
            label: "applyCustomShift",
            actorMemberId: actorMemberId
        )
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

    private func persistShift(
        familyId: String,
        changed: [Todo],
        snapshot: [Todo],
        label: String,
        actorMemberId: String
    ) {
        let updates = changed.map { todo in
            (todoId: todo.id, fields: shiftFields(for: todo))
        }

        Task {
            do {
                try await todoRepo.batchUpdateTodos(
                    familyId: familyId,
                    updates: updates,
                    actorMemberId: actorMemberId
                )
            } catch {
                todos = snapshot
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] \(label) error: \(error)")
            }
        }
    }

    private func persistChainShift(
        familyId: String,
        targetTodoId: String,
        offset: DateComponents,
        changed: [Todo],
        snapshot: [Todo],
        label: String,
        actorMemberId: String
    ) {
        let affectedTodoIds = changed.map(\.id)

        Task {
            do {
                let committed = try await todoRepo.shiftTodosWithChainTransaction(
                    familyId: familyId,
                    targetTodoId: targetTodoId,
                    affectedTodoIds: affectedTodoIds,
                    offset: offset,
                    actorMemberId: actorMemberId,
                    today: Date().isoDateString,
                    expectedUpdatedAtByTodoId: Self.updatedAtPreconditions(
                        from: snapshot,
                        todoIds: affectedTodoIds
                    )
                )
                applyOptimistic(committed)
            } catch {
                todos = snapshot
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] \(label) error: \(error)")
            }
        }
    }

    private func shiftFields(for todo: Todo) -> [String: Any] {
        [
            "window_start": todo.windowStart,
            "window_end": todo.windowEnd,
            "sort_order": todo.sortOrder,
            "shift_intent": encodeShiftIntent(todo.shiftIntent ?? .none)
        ]
    }

    private static func updatedAtPreconditions(from todos: [Todo], todoIds: [String]) -> [String: Date] {
        let todoIdSet = Set(todoIds)
        return Dictionary(uniqueKeysWithValues: todos.compactMap { todo in
            guard todoIdSet.contains(todo.id), let updatedAt = todo.updatedAt else { return nil }
            return (todo.id, updatedAt)
        })
    }
}
