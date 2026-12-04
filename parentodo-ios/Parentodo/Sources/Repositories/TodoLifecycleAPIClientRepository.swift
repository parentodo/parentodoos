import Foundation
import FirebaseAuth
import FirebaseCore

@MainActor
protocol TodoLifecycleAPIClient: TodoServerMutationAPI, Sendable {
    func hardDeleteExpiredTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult

    func upgradeGuide(
        guideId: String,
        subjectMemberId: String,
        toVersion: Int,
        expectedSubscriptionUpdatedAt: Date?
    ) async throws
    func unsubscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date?
    ) async throws

    func shiftChain(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws
    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt]

    func resolveCustomTodoWindow(
        operationId: String,
        payload: TodoCustomTodoCreatePayload
    ) async throws -> TodoCustomTodoWindowResolution
}

struct TodoCustomTodoWindowResolution: Sendable, Equatable {
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let dueAt: Date?
    let expiresAt: Date

    var window: CustomTodoResolvedWindow {
        CustomTodoResolvedWindow(
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: dueAt
        )
    }
}

extension TodoLifecycleAPIClient {
    func resolveCustomTodoWindow(
        operationId: String,
        payload: TodoCustomTodoCreatePayload
    ) async throws -> TodoCustomTodoWindowResolution {
        throw TodoLifecycleAPIError.invalidRequest("Custom Todo window resolution is unavailable.")
    }
}

enum TodoLifecycleAPIError: LocalizedError, Equatable, Sendable {
    case unauthenticated
    case invalidRequest(String)
    case network(String)
    case stale
    /// SR-083: the shift's result ends before today, so the server did not move it.
    case scheduleInPast
    case activityTooLarge
    case schema(String)
    case permissionDenied
    /// D7/LC5: a callable refused a parent who left the family or was deactivated (permission-denied with
    /// details.reason not_family_member or not_active_parent). The one sign on which the device ends a queued op itself.
    case membershipEnded
    /// D7 r1: commitChainShift refused a shift whose op doc is already rejected. Final for the op, and silent: the
    /// rejection had its own report.
    case operationTerminal
    case notFound
    case server(String)

    var errorDescription: String? {
        switch self {
        case .unauthenticated:
            return ErrorText.lifecycleUnauthenticated
        case .invalidRequest(let message):
            return ErrorText.lifecycleInvalidRequest(message)
        case .network(let message):
            return ErrorText.lifecycleNetwork(message)
        case .stale, .operationTerminal:
            return ErrorText.lifecycleStale
        case .scheduleInPast:
            return ErrorText.lifecycleScheduleInPast
        case .activityTooLarge:
            return AppStrings.guides(
                "schedule.error.activity_too_large",
                defaultValue: "This change is too large to save its complete history. "
                    + "Divide the change into smaller scopes."
            )
        case .schema(let message):
            return ErrorText.lifecycleSchema(message)
        case .permissionDenied, .membershipEnded:
            return ErrorText.lifecyclePermissionDenied
        case .notFound:
            return ErrorText.lifecycleNotFound
        case .server(let message):
            return ErrorText.lifecycleServer(message)
        }
    }
}

struct TodoLifecycleMutationReceipt: Sendable, Equatable {
    let updatedAt: Date
    let acknowledgedAt: Date
    let todos: [Todo]
}

@MainActor
final class TodoLifecycleAPIClientRepository: TodoLifecycleAPIClient, @unchecked Sendable {
    let session: URLSession
    let bearerTokenProvider: () async throws -> String
    let baseURL: URL
    let databaseID: String
    let clock: AppClock

    init(
        session: URLSession,
        bearerTokenProvider: @escaping () async throws -> String,
        baseURL: URL,
        databaseID: String,
        clock: AppClock
    ) {
        self.session = session
        self.bearerTokenProvider = bearerTokenProvider
        self.baseURL = baseURL
        self.databaseID = databaseID
        self.clock = clock
    }

    convenience init(
        session: URLSession = .shared,
        auth: Auth = Auth.auth(),
        projectID: String? = nil,
        databaseID: String = UserRepository.databaseName,
        clock: AppClock
    ) {
        let resolvedProjectID = projectID ?? FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        let baseURL = Self.lifecycleBaseURL(
            projectID: resolvedProjectID,
            useEmulators: UserRepository.useEmulators
        )
        self.init(
            session: session,
            bearerTokenProvider: {
                guard let user = auth.currentUser else {
                    throw TodoLifecycleAPIError.unauthenticated
                }
                return try await withCheckedThrowingContinuation { continuation in
                    user.getIDToken { token, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else if let token {
                            continuation.resume(returning: token)
                        } else {
                            continuation.resume(throwing: TodoLifecycleAPIError.unauthenticated)
                        }
                    }
                }
            },
            baseURL: baseURL,
            databaseID: databaseID,
            clock: clock
        )
    }

    private static func lifecycleBaseURL(projectID: String, useEmulators: Bool) -> URL {
        var components = URLComponents()
        components.scheme = useEmulators ? "http" : "https"
        components.host = useEmulators
            ? EmulatorEndpoints.host
            : "us-central1-\(projectID).cloudfunctions.net"
        components.port = useEmulators ? EmulatorEndpoints.functionsPort : nil
        components.path = useEmulators ? "/\(projectID)/us-central1" : ""
        guard let url = components.url else {
            preconditionFailure("Unable to construct Todo lifecycle API URL")
        }
        return url
    }
}
