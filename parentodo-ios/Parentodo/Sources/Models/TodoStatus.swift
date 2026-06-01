import Foundation

/// Lifecycle state stored on every todo.
enum TodoStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case done
    case skipped
    case archived
    case deleted

    /// Transitional legacy value kept until repository/UI migration rewrites
    /// existing reads and writes to `pending`.
    case open

    var isActive: Bool {
        self == .pending || self == .open
    }

    var isTerminal: Bool {
        switch self {
        case .done, .skipped, .archived, .deleted:
            return true
        case .pending, .open:
            return false
        }
    }

    var isRemoved: Bool {
        self == .archived || self == .deleted
    }

    func canTransition(to next: Self) -> Bool {
        switch (self, next) {
        case let (current, proposed) where current == proposed:
            return true
        case (.open, .pending), (.pending, .open):
            // Temporary compatibility while repository/UI callers migrate from
            // `open` to `pending`; not a product lifecycle transition.
            return true
        case (.pending, .done), (.pending, .skipped), (.pending, .archived):
            return true
        case (.done, .pending), (.skipped, .pending):
            return true
        case (.archived, .pending), (.archived, .done), (.archived, .skipped):
            return true
        case (.archived, .deleted):
            return true
        case (.deleted, .pending), (.deleted, .done), (.deleted, .skipped):
            return true
        default:
            return false
        }
    }
}
