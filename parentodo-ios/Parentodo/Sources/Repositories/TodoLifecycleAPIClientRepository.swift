import Foundation
import FirebaseAuth
import FirebaseCore

@MainActor
protocol TodoLifecycleAPIClient: TodoServerMutationAPI, Sendable {
    func transitionTodoStatus(
        familyId: String,
        todoId: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date,
        occurredOn: String?
    ) async throws -> TodoMutationResult

    func archiveTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult

    func restoreTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult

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
    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws -> [Todo]

    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt]
}
@MainActor
extension TodoLifecycleAPIClient {
    func transitionTodoStatus(
        familyId: String,
        todoId: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await transitionTodoStatus(
            familyId: familyId,
            todoId: todoId,
            targetStatus: targetStatus,
            expectedUpdatedAt: expectedUpdatedAt,
            occurredOn: nil
        )
    }
}

enum TodoLifecycleAPIError: LocalizedError, Equatable, Sendable {
    case unauthenticated
    case invalidRequest(String)
    case network(String)
    case stale
    case activityTooLarge
    case schema(String)
    case permissionDenied
    case notFound
    case server(String)

    var errorDescription: String? {
        switch self {
        case .unauthenticated:
            return "Authentication is required."
        case .invalidRequest(let message):
            return "Invalid lifecycle request: \(message)"
        case .network(let message):
            return "Lifecycle API network failure: \(message)"
        case .stale:
            return "The lifecycle data changed before this request completed."
        case .activityTooLarge:
            return AppStrings.guides(
                "schedule.error.activity_too_large",
                defaultValue: "This change is too large to save its complete history. "
                    + "Divide the change into smaller scopes."
            )
        case .schema(let message):
            return "Invalid lifecycle API response: \(message)"
        case .permissionDenied:
            return "Permission denied by the lifecycle API."
        case .notFound:
            return "The lifecycle target was not found."
        case .server(let message):
            return "Lifecycle API server failure: \(message)"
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

    init(
        session: URLSession,
        bearerTokenProvider: @escaping () async throws -> String,
        baseURL: URL,
        databaseID: String
    ) {
        self.session = session
        self.bearerTokenProvider = bearerTokenProvider
        self.baseURL = baseURL
        self.databaseID = databaseID
    }

    convenience init(
        session: URLSession = .shared,
        auth: Auth = Auth.auth(),
        projectID: String? = nil,
        databaseID: String = UserRepository.databaseName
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
            databaseID: databaseID
        )
    }

    private static func lifecycleBaseURL(projectID: String, useEmulators: Bool) -> URL {
        var components = URLComponents()
        components.scheme = useEmulators ? "http" : "https"
        components.host = useEmulators
            ? "127.0.0.1"
            : "us-central1-\(projectID).cloudfunctions.net"
        components.port = useEmulators ? EmulatorEndpoints.functionsPort : nil
        components.path = useEmulators ? "/\(projectID)/us-central1" : ""
        guard let url = components.url else {
            preconditionFailure("Unable to construct Todo lifecycle API URL")
        }
        return url
    }
}
