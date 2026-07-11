import Foundation
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore

@MainActor
protocol TodoLifecycleAPIClient: TodoServerMutationAPI, Sendable {
    func transitionTodoStatus(
        familyId: String,
        todoId: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date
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

    func subscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date?
    ) async throws
    func resubscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date?
    ) async throws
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

enum TodoLifecycleAPIError: LocalizedError, Equatable, Sendable {
    case unauthenticated
    case invalidRequest(String)
    case network(String)
    case stale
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
    private let session: URLSession
    private let bearerTokenProvider: () async throws -> String
    private let baseURL: URL
    private let databaseID: String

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
        let baseURL = URL(
            string: UserRepository.useEmulators
                ? "http://127.0.0.1:5001/\(resolvedProjectID)/us-central1"
                : "https://us-central1-\(resolvedProjectID).cloudfunctions.net"
        )!

        self.init(
            session: session,
            bearerTokenProvider: {
                guard let user = auth.currentUser else {
                    throw TodoLifecycleAPIError.unauthenticated
                }
                return try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<String, Error>) in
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

    func committedCall(
        _ name: String,
        _ values: [String: Any],
        snapshotKey: String = "updatedTodos"
    ) async throws -> [TodoLifecycleMutationReceipt] {
        let token: String
        do { token = try await bearerTokenProvider() }
        catch let error as TodoLifecycleAPIError { throw error }
        catch { throw TodoLifecycleAPIError.network(String(describing: error)) }
        var request = URLRequest(url: baseURL.appendingPathComponent(name))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "data": values.merging(["databaseId": databaseID]) { _, new in new }
        ])
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw TodoLifecycleAPIError.network(String(describing: error)) }
        guard let http = response as? HTTPURLResponse else {
            throw TodoLifecycleAPIError.network("Invalid response")
        }
        guard (200..<300).contains(http.statusCode) else { throw classify(data: data, status: http.statusCode) }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = json["result"] as? [String: Any],
              let updatedAt = (body["updatedAt"] as? String).flatMap(Self.parseISO8601),
              let acknowledgedAt = (body["acknowledgedAt"] as? String).flatMap(Self.parseISO8601),
              let raw = body[snapshotKey] as? [[String: Any]], !raw.isEmpty
        else { throw TodoLifecycleAPIError.schema("Missing or malformed committed Todo snapshots") }
        let todos = raw.compactMap { item -> Todo? in
            guard let id = item["id"] as? String else { return nil }
            var mapped = item
            for key in ["updated_at", "created_at", "due_at", "completed_at", "archived_at", "deleted_at", "pending_purge_at"] {
                if let string = mapped[key] as? String, let date = Self.parseISO8601(string) {
                    mapped[key] = Timestamp(date: date)
                }
            }
            return TodoRepository.todoFromTransactionData(id: id, data: mapped)
        }
        guard todos.count == raw.count, !todos.isEmpty else {
            throw TodoLifecycleAPIError.schema("Malformed committed Todo snapshots")
        }
        return [TodoLifecycleMutationReceipt(updatedAt: updatedAt, acknowledgedAt: acknowledgedAt, todos: todos)]
    }
    func call(
        _ name: String,
        _ values: [String: Any]
    ) async throws -> TodoMutationResult {
        let token: String
        do {
            token = try await bearerTokenProvider()
        } catch let error as TodoLifecycleAPIError {
            throw error
        } catch {
            throw TodoLifecycleAPIError.network(String(describing: error))
        }

        let url = baseURL.appendingPathComponent(name)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let requestData = values.merging(["databaseId": databaseID]) { _, new in new }
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["data": requestData]
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TodoLifecycleAPIError.network(String(describing: error))
        }

        guard let http = response as? HTTPURLResponse else {
            throw TodoLifecycleAPIError.network("Invalid response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw classify(data: data, status: http.statusCode)
        }

        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let body = json["result"] as? [String: Any]
        else {
            throw TodoLifecycleAPIError.schema("Malformed response")
        }

        guard let updatedAtString = body["updatedAt"] as? String,
              let updatedAt = Self.parseISO8601(updatedAtString) else {
            throw TodoLifecycleAPIError.schema("Missing or malformed updatedAt")
        }

        guard let acknowledgedAtString = body["acknowledgedAt"] as? String,
              let acknowledgedAt = Self.parseISO8601(acknowledgedAtString) else {
            throw TodoLifecycleAPIError.schema("Missing or malformed acknowledgedAt")
        }

        return TodoMutationResult(
            updatedAt: updatedAt,
            activityId: body["activityId"] as? String,
            acknowledgedAt: acknowledgedAt
        )
    }

    func classify(data: Data, status: Int) -> TodoLifecycleAPIError {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let errorBody = (json?["error"] as? [String: Any]) ?? [:]
        let message = errorBody["message"] as? String ?? "HTTP \(status)"
        let callableStatus = (errorBody["status"] as? String)?.uppercased()

        if status == 401 || callableStatus == "UNAUTHENTICATED" {
            return .unauthenticated
        }
        if status == 403 || callableStatus == "PERMISSION_DENIED" {
            return .permissionDenied
        }
        if status == 404 || callableStatus == "NOT_FOUND" {
            return .notFound
        }
        if callableStatus == "FAILED_PRECONDITION"
            || status == 412
            || message.contains("stale") {
            return .stale
        }
        if callableStatus == "INVALID_ARGUMENT" || status == 400 {
            return .invalidRequest(message)
        }
        return .server(message)
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}
