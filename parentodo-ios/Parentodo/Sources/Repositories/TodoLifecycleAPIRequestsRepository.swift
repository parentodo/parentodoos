import Foundation

@MainActor
extension TodoLifecycleAPIClientRepository {
    func transitionTodoStatus(
        _ request: TodoStatusTransitionRequest,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoMutationResult {
        guard request.occurredOn.map(CivilDatePolicy.isCanonical) ?? true else {
            throw TodoLifecycleAPIError.invalidRequest("Invalid occurred_on civil date")
        }
        return try await call(
            "transitionTodoStatus",
            [
                "operationId": context.operationID,
                "todoId": request.todoID,
                "targetStatus": request.targetStatus.rawValue,
                "expectedUpdatedAt": iso(request.expectedUpdatedAt),
                "occurred_on": request.occurredOn.map { $0 as Any } ?? NSNull()
            ]
        )
    }

    func todoLifecycleResult(
        endpoint: TodoLifecycleEndpoint,
        request: TodoLifecycleRevisionRequest,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoMutationResult {
        try await call(
            endpoint.rawValue,
            [
                "operationId": context.operationID,
                "todoId": request.todoID,
                "expectedUpdatedAt": iso(request.expectedUpdatedAt)
            ]
        )
    }

    func unsubscribeGuideResult(
        _ request: TodoLifecycleGuideRequest,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoMutationResult {
        try await call(
            "unsubscribeGuide",
            guideValues(request, context: context)
        )
    }

    func upgradeGuideResult(
        _ request: TodoLifecycleGuideRequest,
        toVersion: Int,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoMutationResult {
        let values = guideValues(request, context: context).merging(
            ["toVersion": toVersion]
        ) { _, replacement in
            replacement
        }
        return try await call("upgradeGuide", values)
    }

    func shiftChainResult(
        _ request: TodoLifecycleChainShiftRequest,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoMutationResult {
        let receipts = try await shiftChainCommitted(request, context: context)
        guard let receipt = receipts.first else {
            throw TodoLifecycleAPIError.schema("Missing chain mutation receipt")
        }
        return mutationResult(from: receipt)
    }

    func shiftChainCommitted(
        _ request: TodoLifecycleChainShiftRequest,
        context: TodoLifecycleOperationContext
    ) async throws -> [TodoLifecycleMutationReceipt] {
        try validateChainShift(request)
        return try await committedCall(
            "commitChainShift",
            [
                "operationId": context.operationID,
                "targetTodoId": request.targetTodoID,
                "chainIntent": shiftIntent(for: request.offset),
                "expectedUpdatedAtByTodoId": request.expectedUpdatedAtByTodoID.mapValues(iso)
            ]
        )
    }

    func createCustomTodoResult(
        _ payload: TodoCustomTodoCreatePayload,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoMutationResult {
        let receipt = try await createCustomTodoReceipt(payload, context: context)
        return mutationResult(from: receipt)
    }

    func createCustomTodoReceipt(
        _ payload: TodoCustomTodoCreatePayload,
        context: TodoLifecycleOperationContext
    ) async throws -> TodoLifecycleMutationReceipt {
        let request = TodoCustomTodoRequest(
            title: payload.title,
            memberIds: payload.memberIds,
            subjectKind: payload.subjectKind,
            guideId: payload.guideId,
            windowStart: payload.windowStart,
            windowEnd: payload.windowEnd,
            precision: payload.precision,
            dueAt: payload.dueAt,
            actorMemberId: payload.actorMemberId
        )
        try validateCustomTodo(request, context: context)
        let receipts = try await committedCall(
            "createCustomTodos",
            customTodoValues(payload, context: context),
            snapshotKey: "createdTodos"
        )
        guard let receipt = receipts.first else {
            throw TodoLifecycleAPIError.schema("Missing custom Todo creation receipt")
        }
        return receipt
    }

    private func guideValues(
        _ request: TodoLifecycleGuideRequest,
        context: TodoLifecycleOperationContext
    ) -> [String: Any] {
        [
            "operationId": context.operationID,
            "guideId": request.guideID,
            "subjectMemberId": request.subjectMemberID,
            "expectedSubscriptionUpdatedAt": request.expectedSubscriptionUpdatedAt
                .map { iso($0) as Any } ?? NSNull()
        ]
    }

}
