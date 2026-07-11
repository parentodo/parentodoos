import Foundation

/// Lifecycle state stored on every todo.
enum TodoStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case done
    case skipped
    case archived

    var isActive: Bool {
        self == .pending
    }

    var isTerminal: Bool {
        switch self {
        case .done, .skipped, .archived:
            return true
        case .pending:
            return false
        }
    }

    var isRemoved: Bool {
        self == .archived
    }

    func canTransition(to next: Self) -> Bool {
        switch (self, next) {
        case let (current, proposed) where current == proposed:
            return true
        case (.pending, .done), (.pending, .skipped), (.pending, .archived):
            return true
        case (.done, .pending), (.skipped, .pending):
            return true
        case (.archived, .pending), (.archived, .done), (.archived, .skipped):
            return true
        default:
            return false
        }
    }
}
