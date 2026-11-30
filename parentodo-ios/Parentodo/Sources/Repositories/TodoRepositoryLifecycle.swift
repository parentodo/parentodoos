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
            // LC5e: a callable's membership refusal ends the op on this device; the caller shows its alert. Any other
            // permission-denied (a Rules denial, actor_member_mismatch) stays queued, and the drain writes the
            // rejection an active parent may write (review r1 of sync-d-d7).
            if case TodoLifecycleAPIError.membershipEnded = error {
                endOperationLocally(operation, familyId: operation.familyId, code: .permissionDenied, alerted: true)
            }
            guard let code = Self.retryCode(for: error) else { throw error }
            CrashLogger.log("[TodoRepo] operation queued for retry: \(operation.id) \(code.rawValue) \(error)")
            throw TodoMutationQueuedForRetry()
        }
    }

    /// Keep this in step with `TodoMutationOperationFailure.operationErrorCode`.
    nonisolated private static func retryCode(for error: Error) -> TodoMutationErrorCode? {
        guard let lifecycleError = error as? TodoLifecycleAPIError else { return nil }
        switch lifecycleError {
        case .network: return .network
        case .server: return .server
        case .unauthenticated, .invalidRequest, .activityTooLarge, .stale, .scheduleInPast, .schema,
             .permissionDenied, .membershipEnded, .operationTerminal, .notFound:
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
        let expectedUpdatedAt = try await syncStorage.cachedTodoUpdatedAt(familyId: familyId, todoId: todoId)
        let operation = TodoMutationOperation(
            familyId: familyId,
            actorUID: try requiredOperationActorUID(),
            payload: payload(
                TodoLifecyclePayload(
                    todoId: todoId,
                    actorMemberId: actorMemberId,
                    expectedUpdatedAt: expectedUpdatedAt
                )
            ),
            createdAt: clock()
        )
        _ = try await enqueueAndReplay(operation)
    }
}
