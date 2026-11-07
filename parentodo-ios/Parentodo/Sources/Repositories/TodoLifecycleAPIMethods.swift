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

    /// A queued selection carries the day it was saved on, and the server rejects an anchor that is
    /// more than two days old. A month selection resolves from its own year, month and portion, so
    /// refreshing the anchor keeps the derived window identical. Every other selection keeps the
    /// window the user saw as a pinned payload, so the pick survives the delay.
    func replayStableCustomTodoPayload(
        _ payload: TodoCustomTodoCreatePayload,
        now: Date = Date()
    ) -> TodoCustomTodoCreatePayload {
        guard let today = payload.today, let selection = payload.selection,
              today != now.isoDateString else {
            return payload
        }
        if selection.kind == .month {
            return TodoCustomTodoCreatePayload(
                title: payload.title, memberIds: payload.memberIds, subjectKind: payload.subjectKind,
                guideId: payload.guideId, windowStart: payload.windowStart,
                windowEnd: payload.windowEnd, precision: payload.precision, dueAt: payload.dueAt,
                actorMemberId: payload.actorMemberId, selection: selection,
                today: now.isoDateString, firstWeekday: payload.firstWeekday
            )
        }
        return TodoCustomTodoCreatePayload(
            title: payload.title, memberIds: payload.memberIds, subjectKind: payload.subjectKind,
            guideId: payload.guideId, windowStart: payload.windowStart,
            windowEnd: payload.windowEnd, precision: payload.precision, dueAt: payload.dueAt,
            actorMemberId: payload.actorMemberId
        )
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
        case .statusTransition(let value):
            return try await transitionTodoStatus(
                TodoStatusTransitionRequest(payload: value),
                context: context
            )
        case .scheduleShift(let value):
            return try await shiftChainResult(
                TodoLifecycleChainShiftRequest(payload: value),
                context: context
            )
        case .customTodoCreate(let value):
            return try await createCustomTodoResult(
                replayStableCustomTodoPayload(value),
                context: context
            )
        case .softDeleteTodo(let value):
            return try await lifecycleResult(value, endpoint: .archiveTodo, context: context)
        case .archiveTodo(let value):
            return try await lifecycleResult(value, endpoint: .archiveTodo, context: context)
        case .restoreTodo(let value), .undoDeleteTodo(let value):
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

    func transitionTodoStatus(
        familyId: String,
        todoId: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        let request = TodoStatusTransitionRequest(
            todoID: todoId,
            targetStatus: targetStatus,
            expectedUpdatedAt: expectedUpdatedAt
        )
        return try await transitionTodoStatus(
            request,
            context: .new(familyID: familyId)
        )
    }
    func transitionTodoStatus(
        familyId: String,
        todoId: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date,
        occurredOn: String?
    ) async throws -> TodoMutationResult {
        let request = TodoStatusTransitionRequest(
            todoID: todoId,
            targetStatus: targetStatus,
            expectedUpdatedAt: expectedUpdatedAt,
            occurredOn: occurredOn
        )
        return try await transitionTodoStatus(
            request,
            context: .new(familyID: familyId)
        )
    }

    func archiveTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await todoLifecycleResult(
            endpoint: .archiveTodo,
            request: TodoLifecycleRevisionRequest(
                todoID: todoId,
                expectedUpdatedAt: expectedUpdatedAt
            ),
            context: .new(familyID: familyId)
        )
    }

    func restoreTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await todoLifecycleResult(
            endpoint: .restoreTodo,
            request: TodoLifecycleRevisionRequest(
                todoID: todoId,
                expectedUpdatedAt: expectedUpdatedAt
            ),
            context: .new(familyID: familyId)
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
