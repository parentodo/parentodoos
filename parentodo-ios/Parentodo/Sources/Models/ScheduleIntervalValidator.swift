import Foundation

// MARK: - ScheduleIntervalValidator

/// Enforces rule-to-rule minimum intervals inside one guide subscription.
enum ScheduleIntervalValidator {
    struct Violation: Equatable, Sendable {
        let todoId: String
        let previousTodoId: String
        let requiredInterval: DateComponents
        let actualStartDate: String
        let suggestedMinimumStartDate: String
    }

    enum ValidationError: LocalizedError, Equatable {
        case minIntervalViolation(Violation)

        var errorDescription: String? {
            switch self {
            case .minIntervalViolation(let violation):
                return "Previous rule requires a minimum interval before this todo. "
                    + "Earliest allowed date is \(violation.suggestedMinimumStartDate)."
            }
        }
    }

    static func validate(changedTodos: [Todo], against allTodos: [Todo]) throws {
        guard !changedTodos.isEmpty else { return }

        var todosById = Dictionary(uniqueKeysWithValues: allTodos.map { ($0.id, $0) })
        for todo in changedTodos {
            todosById[todo.id] = todo
        }
        let effectiveTodos = Array(todosById.values)

        for todo in changedTodos where todo.status == .pending {
            try validate(todo: todo, in: effectiveTodos)
        }
    }

    private static func validate(todo: Todo, in allTodos: [Todo]) throws {
        guard let interval = todo.scheduleRule?.minIntervalFromPrevious,
              let subscriptionId = todo.subscriptionId,
              !subscriptionId.isEmpty,
              let previous = previousRuleTodo(for: todo, in: allTodos),
              let minimumStart = minimumStartDate(after: previous, interval: interval)
        else { return }

        guard todo.windowStart < minimumStart else { return }

        throw ValidationError.minIntervalViolation(Violation(
            todoId: todo.id,
            previousTodoId: previous.id,
            requiredInterval: interval.normalizedIntervalOffset,
            actualStartDate: todo.windowStart,
            suggestedMinimumStartDate: minimumStart
        ))
    }

    private static func previousRuleTodo(for todo: Todo, in allTodos: [Todo]) -> Todo? {
        guard let subscriptionId = todo.subscriptionId else { return nil }

        return allTodos
            .filter {
                $0.id != todo.id
                    && $0.subscriptionId == subscriptionId
                    && $0.scheduleRule != nil
                    && $0.sortOrder < todo.sortOrder
            }
            .max { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                return lhs.id < rhs.id
            }
    }

    private static func minimumStartDate(after previous: Todo, interval: DateComponents) -> String? {
        guard let previousStart = Date.fromISODateString(previous.windowStart),
              let minimumStart = interval.normalizedIntervalOffset.applyingAsSingleTodoOffset(
                to: previousStart,
                calendar: ScheduleResolver.gregorianCalendar
              )
        else { return nil }

        return minimumStart.isoDateString
    }
}

private extension DateComponents {
    var normalizedIntervalOffset: DateComponents {
        DateComponents().addingTodoSchedulingFields(self)
    }
}
