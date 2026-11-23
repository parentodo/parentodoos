import Foundation

enum TodoLifecycleErrorClassifier {
    static func classify(data: Data, status: Int) -> TodoLifecycleAPIError {
        let context = errorContext(from: data, status: status)
        if let authenticationError = authenticationError(
            status: context.status,
            callableStatus: context.callableStatus
        ) {
            return authenticationError
        }
        if context.callableStatus == "FAILED_PRECONDITION",
           context.message == "activity_size_exceeded" {
            return .activityTooLarge
        }
        // SR-083 (Q-09): a shift whose result ends before today was not moved; it is
        // not a change from another device. A custom create whose picked week already
        // ended (SR-073) gets the same message as INVALID_ARGUMENT.
        if context.callableStatus == "FAILED_PRECONDITION" || context.callableStatus == "INVALID_ARGUMENT",
           context.message == "window_end_before_today" {
            return .scheduleInPast
        }
        if isStale(context) {
            return .stale
        }
        if isInvalidRequest(context) {
            return .invalidRequest(context.message)
        }
        return .server(context.message)
    }

    private static func errorContext(
        from data: Data,
        status: Int
    ) -> TodoLifecycleErrorContext {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let body = (json?["error"] as? [String: Any]) ?? [:]
        return TodoLifecycleErrorContext(
            status: status,
            callableStatus: (body["status"] as? String)?.uppercased(),
            message: body["message"] as? String ?? "HTTP \(status)"
        )
    }

    private static func authenticationError(
        status: Int,
        callableStatus: String?
    ) -> TodoLifecycleAPIError? {
        switch (status, callableStatus) {
        case (401, _), (_, "UNAUTHENTICATED"):
            return .unauthenticated
        case (403, _), (_, "PERMISSION_DENIED"):
            return .permissionDenied
        case (404, _), (_, "NOT_FOUND"):
            return .notFound
        default:
            return nil
        }
    }

    private static func isStale(_ context: TodoLifecycleErrorContext) -> Bool {
        switch (context.status, context.callableStatus) {
        case (412, _), (_, "FAILED_PRECONDITION"):
            return true
        default:
            return context.message.contains("stale")
        }
    }

    private static func isInvalidRequest(_ context: TodoLifecycleErrorContext) -> Bool {
        switch (context.status, context.callableStatus) {
        case (400, _), (_, "INVALID_ARGUMENT"):
            return true
        default:
            return false
        }
    }
}

private struct TodoLifecycleErrorContext {
    let status: Int
    let callableStatus: String?
    let message: String
}
