import Foundation
import FirebaseFirestore

extension TodoRepository {
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await submitTodoLifecycleOperation(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            payload: { .softDeleteTodo($0) }
        )
    }

    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await submitTodoLifecycleOperation(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            payload: { .archiveTodo($0) }
        )
    }

    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await submitTodoLifecycleOperation(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            payload: { .restoreTodo($0) }
        )
    }

    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await submitTodoLifecycleOperation(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            payload: { .undoDeleteTodo($0) }
        )
    }

    func permanentlyDeleteTodo(
        familyId: String,
        todoId: String,
        actorMemberId: String
    ) async throws {
        try await submitTodoLifecycleOperation(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            payload: { .permanentlyDeleteTodo($0) }
        )
    }

    func requiredOperationActorUID() throws -> String {
        guard let actorUID = operationActorUIDProvider()?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !actorUID.isEmpty else {
            throw TodoRepositoryMutationError.operationUnavailable
        }
        return actorUID
    }
    func requiredOperationActorMemberID(
        familyId: String,
        actorUID: String
    ) async throws -> String {
        if let operationActorMemberIDProvider {
            return try await operationActorMemberIDProvider(familyId, actorUID)
        }
        let members = try await fetchMembers(familyId: familyId)
        guard let member = members.first(where: {
            $0.userId == actorUID && $0.isParent && !$0.isArchived && !$0.isDeleted
        }) else {
            throw TodoRepositoryMutationError.operationUnavailable
        }
        return member.id
    }

    func enqueueAndReplay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        guard Self.clientLifecycleRequest(operation) != nil || serverMutationAPI != nil
            || (operation.type == .customTodoCreate && lifecycleAPI != nil) else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        guard operation.isValidForPersistence else {
            throw TodoRepositoryMutationError.invalidPayload
        }
        try enqueue(operation)
        do {
            return try await replay(operation)
        } catch {
            guard let code = Self.retryCode(for: error) else { throw error }
            CrashLogger.log("[TodoRepo] operation queued for retry: \(operation.id) \(error)")
            throw TodoMutationQueuedForRetry(
                code: code,
                underlyingDescription: error.localizedDescription
            )
        }
    }

    /// Keep this in step with `TodoMutationOperationFailure.operationErrorCode`.
    private nonisolated static func retryCode(for error: Error) -> TodoMutationErrorCode? {
        guard let lifecycleError = error as? TodoLifecycleAPIError else { return nil }
        switch lifecycleError {
        case .network: return .network
        case .server: return .server
        case .unauthenticated, .invalidRequest, .activityTooLarge, .stale, .schema,
             .permissionDenied, .notFound:
            return nil
        }
    }

    private func submitTodoLifecycleOperation(
        familyId: String,
        todoId: String,
        actorMemberId: String,
        payload: (TodoLifecyclePayload) -> TodoMutationPayload
    ) async throws {
        try validateActorMemberId(actorMemberId)
        let expectedUpdatedAt = try await lifecycleUpdatedAt(familyId: familyId, todoId: todoId)
        let operation = TodoMutationOperation(
            familyId: familyId,
            actorUID: try requiredOperationActorUID(),
            payload: payload(
                TodoLifecyclePayload(
                    todoId: todoId,
                    actorMemberId: actorMemberId,
                    expectedUpdatedAt: expectedUpdatedAt
                )
            )
        )
        _ = try await enqueueAndReplay(operation)
    }

    private func lifecycleUpdatedAt(familyId: String, todoId: String) async throws -> Date {
        let reference = db.collection("family").document(familyId)
            .collection("todos").document(todoId)
        let snapshot: DocumentSnapshot
        do {
            snapshot = try await reference.getDocument(source: .cache)
        } catch {
            snapshot = try await reference.getDocument()
        }
        guard let timestamp = snapshot.data()?["updated_at"] as? Timestamp else {
            throw TodoLifecycleAPIError.schema("Todo updated_at is unavailable in the local revision cache")
        }
        return TodoMutationTimestampRepository.revisionDate(timestamp)
    }
}
