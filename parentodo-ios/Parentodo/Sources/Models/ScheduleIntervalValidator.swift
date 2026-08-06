import Foundation

// MARK: - ScheduleIntervalValidator

/// Legacy error shape retained while callers migrate to `ScheduleIntervalEvaluator`.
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
}
