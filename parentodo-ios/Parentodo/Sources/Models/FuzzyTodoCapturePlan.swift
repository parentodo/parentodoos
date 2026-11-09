import Foundation

struct FuzzyTodoCapturePlan: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        case month(year: Int, month: Int, portion: TodoDateSelection.Portion)
        case week(kind: TodoDateSelection.Kind)
    }

    let title: String
    let scope: Scope
}
