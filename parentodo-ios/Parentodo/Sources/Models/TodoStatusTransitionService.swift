import Foundation

enum TodoLifecycleAction: Equatable {
    case archive
    case restore
    case softDelete
    case undoDelete
    case purge
}

enum TodoPurgeConfirmationState: Equatable {
    case unavailable(String)
    case requiresUndoWindow(Date)
    case requiresConfirmation
}

struct TodoLifecycleTransition: Equatable {
    let todo: Todo
    let fields: [String: Any]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.todo == rhs.todo
            && NSDictionary(dictionary: lhs.fields).isEqual(to: rhs.fields)
    }
}

struct TodoStatusTransitionService {
    let undoWindow: TimeInterval
    let archiveRetention: TimeInterval

    init(undoWindow: TimeInterval = 10, archiveRetention: TimeInterval = 30 * 24 * 60 * 60) {
        self.undoWindow = undoWindow
        self.archiveRetention = archiveRetention
    }
}
