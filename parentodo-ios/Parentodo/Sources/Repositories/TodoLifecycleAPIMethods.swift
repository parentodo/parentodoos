import Foundation

@MainActor
extension TodoLifecycleAPIClientRepository {
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        let context = TodoLifecycleOperationContext(
            familyID: operation.familyId,
            operationID: operation.id
        )
        return try await apply(operation.payload, context: context)
    }

    private func apply(
        _ payload: TodoMutationPayload,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoMutationResult {
        switch payload {
        case .guideCreate:
            throw TodoLifecycleAPIError.invalidRequest(
                "Guide creation uses the Firestore transaction drain."
            )
        case .statusTransition, .archiveTodo, .restoreTodo:
            throw TodoLifecycleAPIError.invalidRequest(
                "Lifecycle mutation uses the Firestore transaction drain."
            )
        case .scheduleShift(let value):
            return try await shiftChainResult(
                TodoLifecycleChainShiftRequest(payload: value),
                context: context
            )
        case .customTodoCreate:
            throw TodoLifecycleAPIError.invalidRequest(
                "Custom Todo creation uses the Firestore transaction drain."
            )
        case .softDeleteTodo(let value):
            return try await lifecycleResult(value, endpoint: .archiveTodo, context: context)
        case .undoDeleteTodo(let value):
            return try await lifecycleResult(value, endpoint: .restoreTodo, context: context)
        case .permanentlyDeleteTodo(let value):
            return try await lifecycleResult(value, endpoint: .hardDeleteExpiredTodo, context: context)
        case .guideUnsubscribe(let value):
            return try await unsubscribeGuideResult(
                TodoLifecycleGuideRequest(payload: value),
                context: context
            )
        case .guideUpgrade(let value):
            return try await upgradeGuideResult(
                TodoLifecycleGuideRequest(payload: value),
                toVersion: value.toVersion,
                context: context
            )
        }
    }

    private func lifecycleResult(
        _ payload: TodoLifecyclePayload,
        endpoint: TodoLifecycleEndpoint,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoMutationResult {
        try await todoLifecycleResult(
            endpoint: endpoint,
            request: TodoLifecycleRevisionRequest(payload: payload),
            context: context
        )
    }

    func hardDeleteExpiredTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await todoLifecycleResult(
            endpoint: .hardDeleteExpiredTodo,
            request: TodoLifecycleRevisionRequest(
                todoID: todoId,
                expectedUpdatedAt: expectedUpdatedAt
            ),
            context: .new(familyID: familyId)
        )
    }

    func unsubscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) async throws {
        let request = TodoLifecycleGuideRequest(
            guideID: guideId,
            subjectMemberID: subjectMemberId,
            expectedSubscriptionUpdatedAt: expectedSubscriptionUpdatedAt
        )
        _ = try await unsubscribeGuideResult(request, context: .new(familyID: nil))
    }

    func upgradeGuide(
        guideId: String,
        subjectMemberId: String,
        toVersion: Int,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) async throws {
        let request = TodoLifecycleGuideRequest(
            guideID: guideId,
            subjectMemberID: subjectMemberId,
            expectedSubscriptionUpdatedAt: expectedSubscriptionUpdatedAt
        )
        _ = try await upgradeGuideResult(
            request,
            toVersion: toVersion,
            context: .new(familyID: nil)
        )
    }

}
