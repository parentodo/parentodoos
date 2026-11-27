import Foundation

@MainActor
extension TodoLifecycleAPIClientRepository {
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
        // F16 (Q-03): the server judges ended Guide items on the device civil today at send time.
        let today = clock.now().isoDateString(in: clock.calendar().timeZone)
        let values = guideValues(request, context: context).merging(
            ["toVersion": toVersion, "today": today]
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
        // SR-006 (Q-03): the server derives today from the device zone when it evaluates the shift, so a send
        // that waits across local midnight is judged on the right day. Read per send; the queued payload keeps none.
        let timeZone = clock.calendar().timeZone.identifier
        return try await committedCall(
            "commitChainShift",
            [
                "operationId": context.operationID,
                "time_zone": timeZone,
                "targetTodoId": request.targetTodoID,
                "chainIntent": shiftIntent(for: request.offset),
                "mode": request.mode.rawValue,
                "expectedUpdatedAtByTodoId": request.expectedUpdatedAtByTodoID.mapValues(iso)
            ]
        )
    }

    func resolveCustomTodoWindow(
        operationId: String,
        payload: TodoCustomTodoCreatePayload
    ) async throws -> TodoCustomTodoWindowResolution {
        var values: [String: Any] = [
            "operationId": operationId,
            "dueAt": payload.dueAt.map { iso($0) as Any } ?? NSNull()
        ]
        if let selection = payload.selection {
            values["selection"] = selection.jsonValues
        } else {
            // SR-073 (Q-08): a late week drain sends the picked week to keep as a pinned window.
            values["windowStart"] = payload.windowStart
            values["windowEnd"] = payload.windowEnd
            values["precision"] = payload.precision.rawValue
        }
        if let today = payload.today { values["today"] = today }
        if let firstWeekday = payload.firstWeekday { values["firstWeekday"] = firstWeekday }
        if payload.subjectKind == .member {
            values["subjects"] = payload.memberIds.sorted().map { memberId in
                [
                    "todo_id": CustomTodoDocumentBuilder.todoId(
                        operationId: operationId,
                        subjectMemberId: memberId
                    ),
                    "subject_member_id": memberId
                ]
            }
        }
        let body = try await resultObject("resolveCustomTodoWindow", values)
        return try TodoLifecycleResponseDecoder.customTodoWindowResolution(from: body)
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
