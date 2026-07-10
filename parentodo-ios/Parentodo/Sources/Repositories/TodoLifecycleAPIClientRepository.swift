import Foundation
import FirebaseAuth
import FirebaseCore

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

    func subscribeGuide(guideId: String, memberId: String) async throws
    func resubscribeGuide(guideId: String, memberId: String) async throws

    func unsubscribeGuide(
        guideId: String,
        memberId: String,
        expectedRevision: Int
    ) async throws

    func shiftChain(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws
}

enum TodoLifecycleAPIError: Error, Equatable, Sendable {
    case unauthenticated
    case invalidRequest(String)
    case network(String)
    case stale
    case schema(String)
    case permissionDenied
    case notFound
    case server(String)
}

final class TodoLifecycleAPIClientRepository: TodoLifecycleAPIClient, @unchecked Sendable {
    private let session: URLSession
    private let auth: Auth
    private let projectID: String
    private let databaseID: String

    init(
        session: URLSession = .shared,
        auth: Auth = Auth.auth(),
        projectID: String? = nil,
        databaseID: String = UserRepository.databaseName
    ) {
        self.session = session
        self.auth = auth
        self.projectID = projectID ?? FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        self.databaseID = databaseID
    }

    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        switch operation.payload {
        case .statusTransition(let payload):
            return try await transitionTodoStatus(
                familyId: operation.familyId,
                todoId: operation.todoId,
                targetStatus: payload.to,
                expectedUpdatedAt: payload.expectedUpdatedAt
            )
        case .scheduleShift(let payload):
            try await shiftChain(
                familyId: operation.familyId,
                targetTodoId: operation.todoId,
                affectedTodoIds: payload.affectedTodoIds,
                offset: payload.offset,
                expectedUpdatedAtByTodoId: payload.expectedUpdatedAtByTodoId
            )
            return TodoMutationResult(
                updatedAt: Date(),
                activityId: nil,
                acknowledgedAt: Date()
            )
        }
    }

    func transitionTodoStatus(
        familyId: String,
        todoId: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await call(
            "transitionTodoStatus",
            [
                "todoId": todoId,
                "targetStatus": targetStatus.rawValue,
                "expectedUpdatedAt": iso(expectedUpdatedAt)
            ]
        )
    }

    func archiveTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await call(
            "archiveTodo",
            [
                "todoId": todoId,
                "expectedUpdatedAt": iso(expectedUpdatedAt)
            ]
        )
    }

    func restoreTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await call(
            "restoreTodo",
            [
                "todoId": todoId,
                "expectedUpdatedAt": iso(expectedUpdatedAt)
            ]
        )
    }

    func hardDeleteExpiredTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await call(
            "hardDeleteExpiredTodo",
            [
                "todoId": todoId,
                "expectedUpdatedAt": iso(expectedUpdatedAt)
            ]
        )
    }

    func subscribeGuide(guideId: String, memberId: String) async throws {
        _ = try await call(
            "subscribeGuide",
            [
                "guideId": guideId,
                "memberId": memberId
            ]
        )
    }

    func resubscribeGuide(guideId: String, memberId: String) async throws {
        _ = try await call(
            "resubscribeGuide",
            [
                "guideId": guideId,
                "memberId": memberId
            ]
        )
    }

    func unsubscribeGuide(
        guideId: String,
        memberId: String,
        expectedRevision: Int
    ) async throws {
        _ = try await call(
            "unsubscribeGuide",
            [
                "guideId": guideId,
                "memberId": memberId,
                "expectedRevision": expectedRevision
            ]
        )
    }

    func shiftChain(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws {
        guard !affectedTodoIds.isEmpty,
              affectedTodoIds.contains(targetTodoId),
              affectedTodoIds.allSatisfy({ expectedUpdatedAtByTodoId[$0] != nil })
        else {
            throw TodoLifecycleAPIError.invalidRequest("Incomplete chain scope")
        }

        let updates = affectedTodoIds.map { todoID in
            [
                "id": todoID,
                "expected_updated_at": iso(expectedUpdatedAtByTodoId[todoID]!)
            ]
        }
        let offsetPayload: [String: Int] = [
            "day": offset.day ?? 0,
            "month": offset.month ?? 0,
            "year": offset.year ?? 0
        ]
        _ = try await call(
            "commitChainShift",
            [
                "targetTodoId": targetTodoId,
                "updates": updates,
                "offset": offsetPayload
            ]
        )
    }

    private func call(
        _ name: String,
        _ values: [String: Any]
    ) async throws -> TodoMutationResult {
        guard let user = auth.currentUser else {
            throw TodoLifecycleAPIError.unauthenticated
        }

        let token: String
        do {
            token = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<String, Error>) in
                user.getIDToken { token, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let token {
                        continuation.resume(returning: token)
                    } else {
                        continuation.resume(
                            throwing: TodoLifecycleAPIError.unauthenticated
                        )
                    }
                }
            }
        } catch {
            throw TodoLifecycleAPIError.network(String(describing: error))
        }

        let base: String
        if UserRepository.useEmulators {
            base = "http://127.0.0.1:5001/\(projectID)/us-central1"
        } else {
            base = "https://us-central1-\(projectID).cloudfunctions.net"
        }

        guard let url = URL(string: "\(base)/\(name)") else {
            throw TodoLifecycleAPIError.schema("Invalid endpoint")
        }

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

        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let body = (json?["result"] as? [String: Any]) ?? [:]
        let updatedAt = (body["updatedAt"] as? String)
            .flatMap(ISO8601DateFormatter().date) ?? Date()

        return TodoMutationResult(
            updatedAt: updatedAt,
            activityId: body["activityId"] as? String,
            acknowledgedAt: Date()
        )
    }

    private func classify(data: Data, status: Int) -> TodoLifecycleAPIError {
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

    private func iso(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }
}

@MainActor
extension TodoRepository {
    func enqueue(_ operation: TodoMutationOperation) throws {
        guard let mutationStore else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        try mutationStore.append(operation)
    }

    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        guard let mutationStore else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        return try mutationStore.nextHead(familyId: familyId, todoId: todoId)
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        guard let mutationStore, let serverMutationAPI else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        try mutationStore.markInFlight(id: operation.id)
        do {
            let result = try await serverMutationAPI.apply(operation)
            try mutationStore.acknowledge(id: operation.id, result: result)
            return result
        } catch let error as TodoLifecycleAPIError {
            switch error {
            case .network:
                try mutationStore.retry(id: operation.id, error: String(describing: error))
            case .stale, .schema, .unauthenticated, .permissionDenied, .notFound, .invalidRequest:
                try mutationStore.deadLetter(id: operation.id, error: String(describing: error))
            case .server:
                try mutationStore.retry(id: operation.id, error: String(describing: error))
            }
            throw error
        } catch {
            try mutationStore.retry(id: operation.id, error: String(describing: error))
            throw error
        }
    }

    func clearPendingMutations(familyId: String) throws {
        guard let mutationStore else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        try mutationStore.removeFamily(familyId: familyId)
    }
}