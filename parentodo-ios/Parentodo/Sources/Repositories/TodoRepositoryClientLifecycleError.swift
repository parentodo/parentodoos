import Foundation
import FirebaseFirestore

enum TodoClientLifecycleTransactionError: Error, CustomNSError, Equatable {
    case notFound
    case invalidArchiveTransition
    case invalidRestoreTransition
    case invalidStatusTransition
    case invalidOccurredOn
    case malformedTodo
    case windowEndsBeforeToday

    static var errorDomain: String { "TodoClientLifecycleTransaction" }

    var errorCode: Int {
        switch self {
        case .notFound: 2
        case .invalidArchiveTransition: 3
        case .invalidRestoreTransition: 4
        case .invalidStatusTransition: 5
        case .invalidOccurredOn: 6
        case .malformedTodo: 7
        case .windowEndsBeforeToday: 8
        }
    }
}

extension TodoRepository {
    nonisolated static func clientLifecycleError(
        _ error: Error,
        target: TodoClientLifecycleTarget
    ) -> Error {
        if let lifecycleError = error as? TodoLifecycleAPIError { return lifecycleError }
        let nsError = error as NSError
        if nsError.domain == TodoClientLifecycleTransactionError.errorDomain {
            switch nsError.code {
            case TodoClientLifecycleTransactionError.notFound.errorCode:
                // `transitionTodoStatus` maps todo_not_found to FAILED_PRECONDITION (stale),
                // while `lifecycleError` (archive/restore) maps it to NOT_FOUND.
                return target == .transition(.done) || target == .transition(.pending)
                    ? TodoLifecycleAPIError.stale
                    : TodoLifecycleAPIError.notFound
            case TodoClientLifecycleTransactionError.invalidOccurredOn.errorCode:
                return TodoLifecycleAPIError.invalidRequest("invalid_occurred_on")
            case TodoClientLifecycleTransactionError.malformedTodo.errorCode:
                return TodoLifecycleAPIError.schema("Malformed Todo document")
            case TodoClientLifecycleTransactionError.windowEndsBeforeToday.errorCode:
                return TodoLifecycleAPIError.scheduleInPast
            default:
                // `lifecycleError` maps invalid transitions to FAILED_PRECONDITION, which the
                // callable error classifier surfaces as `.stale`.
                return TodoLifecycleAPIError.stale
            }
        }
        guard nsError.domain == FirestoreErrorDomain else {
            return TodoLifecycleAPIError.server(nsError.localizedDescription)
        }
        switch nsError.code {
        case 16:
            return TodoLifecycleAPIError.unauthenticated
        case 7:
            // The transaction validates the state gate before writing, so a state-gate miss returns
            // invalid* -> .stale above. A code 7 here is an authority failure.
            return TodoLifecycleAPIError.permissionDenied
        case 5:
            return TodoLifecycleAPIError.notFound
        case 9:
            return TodoLifecycleAPIError.stale
        case 3:
            return TodoLifecycleAPIError.invalidRequest(nsError.localizedDescription)
        case 1, 4, 8, 14:
            return TodoLifecycleAPIError.network(nsError.localizedDescription)
        default:
            return TodoLifecycleAPIError.server(nsError.localizedDescription)
        }
    }
}
