import Foundation

struct OverduePendingTodoQuery: Sendable, Equatable {
    static let statusField = "status"
    static let windowEndField = "window_end"

    let today: String
    let status = TodoStatus.pending

    var statusValue: String { status.rawValue }

    func matches(_ todo: Todo) -> Bool {
        todo.status == status && todo.windowEnd < today
    }

    func apply(to todos: [Todo]) -> [Todo] {
        todos
            .filter(matches)
            .sorted {
                if $0.windowEnd != $1.windowEnd {
                    return $0.windowEnd < $1.windowEnd
                }
                if $0.windowStart != $1.windowStart {
                    return $0.windowStart < $1.windowStart
                }
                return $0.id < $1.id
            }
    }
}
