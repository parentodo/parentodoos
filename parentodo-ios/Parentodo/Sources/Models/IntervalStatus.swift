import Foundation

// MARK: - IntervalStatus

/// Read-time result for a Todo's minimum interval from its predecessor.
enum IntervalStatus: Equatable, Sendable {
    case satisfied
    case violated
    case unknown
}

/// Pure evaluator for minimum intervals in one Guide subscription.
enum ScheduleIntervalEvaluator {
    /// Evaluates a Todo without persisting derived interval state.
    /// - Parameter occurredOn: Projects the optional completed civil date until Todo owns it.
    static func status(
        for todo: Todo,
        in allTodos: [Todo],
        occurredOn: (Todo) -> String? = { $0.occurredOn }
    ) -> IntervalStatus {
        guard let interval = todo.scheduleRule?.minIntervalFromPrevious,
              let subscriptionId = todo.subscriptionId,
              !subscriptionId.isEmpty,
              isEligible(todo) else {
            return .satisfied
        }

        var todosById = Dictionary(uniqueKeysWithValues: allTodos.map { ($0.id, $0) })
        todosById[todo.id] = todo
        let subscriptionTodos = todosById.values
            .filter { candidate in
                candidate.subscriptionId == subscriptionId && isEligible(candidate)
            }
            .sorted(by: sortOrderThenID)
        let minimumOffset = DateComponents().addingTodoSchedulingFields(interval)

        guard let todoIndex = subscriptionTodos.firstIndex(where: { $0.id == todo.id }),
              todoIndex > subscriptionTodos.startIndex,
              let predecessorDate = effectiveDate(for: subscriptionTodos[todoIndex - 1], occurredOn: occurredOn),
              let todoDate = effectiveDate(for: todo, occurredOn: occurredOn),
              let minimumDate = minimumOffset.applyingAsSingleTodoOffset(
                to: predecessorDate,
                calendar: CivilDatePolicy.calendar
              ) else {
            return .unknown
        }

        return todoDate < minimumDate ? .violated : .satisfied
    }

    private static func isEligible(_ todo: Todo) -> Bool {
        todo.guideId != nil
            && todo.scheduleRule != nil
            && (todo.status == .pending || todo.status == .done)
    }

    private static func effectiveDate(
        for todo: Todo,
        occurredOn: (Todo) -> String?
    ) -> Date? {
        let date = todo.status == .done ? occurredOn(todo) ?? todo.windowStart : todo.windowStart
        return CivilDatePolicy.parse(date)
    }

    private static func sortOrderThenID(_ lhs: Todo, _ rhs: Todo) -> Bool {
        lhs.sortOrder == rhs.sortOrder ? lhs.id < rhs.id : lhs.sortOrder < rhs.sortOrder
    }
}
