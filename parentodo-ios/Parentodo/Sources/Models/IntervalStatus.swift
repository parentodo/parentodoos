import Foundation

enum IntervalStatus: Sendable, Equatable {
    case satisfied
    case violated
    case unknown

    static func effectiveDate(for todo: Todo) -> String {
        guard todo.status == .done else { return todo.windowStart }
        return todo.occurredOn ?? todo.windowStart
    }
}
