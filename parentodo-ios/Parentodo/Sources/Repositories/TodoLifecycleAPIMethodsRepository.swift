import Foundation

@MainActor
extension TodoLifecycleAPIClientRepository {
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        switch operation.payload {
        case .guideCreate:
            throw TodoLifecycleAPIError.invalidRequest("Guide creation uses the Firestore transaction drain.")
        case .statusTransition(let payload):
            return try await transitionTodoStatus(
                familyId: operation.familyId,
                todoId: payload.todoId,
                targetStatus: payload.to,
                expectedUpdatedAt: payload.expectedUpdatedAt,
                operationID: operation.id
            )
        case .scheduleShift(let payload):
            return try await shiftChainResult(
                familyId: operation.familyId,
                targetTodoId: payload.targetTodoId,
                affectedTodoIds: payload.affectedTodoIds,
                offset: payload.offset,
                expectedUpdatedAtByTodoId: payload.expectedUpdatedAtByTodoId,
                operationID: operation.id
            )
        case .customTodoCreate(let payload):
            return try await createCustomTodoResult(
                familyId: operation.familyId,
                payload: payload,
                operationID: operation.id
            )
        case .softDeleteTodo(let payload), .archiveTodo(let payload):
            return try await archiveTodo(
                familyId: operation.familyId,
                todoId: payload.todoId,
                expectedUpdatedAt: payload.expectedUpdatedAt,
                operationID: operation.id
            )
        case .restoreTodo(let payload), .undoDeleteTodo(let payload):
            return try await restoreTodo(
                familyId: operation.familyId,
                todoId: payload.todoId,
                expectedUpdatedAt: payload.expectedUpdatedAt,
                operationID: operation.id
            )
        case .permanentlyDeleteTodo(let payload):
            return try await hardDeleteExpiredTodo(
                familyId: operation.familyId,
                todoId: payload.todoId,
                expectedUpdatedAt: payload.expectedUpdatedAt,
                operationID: operation.id
            )
        case .guideUnsubscribe(let payload):
            return try await unsubscribeGuideResult(
                guideId: payload.guideId,
                subjectMemberId: payload.subjectMemberId,
                expectedSubscriptionUpdatedAt: nil,
                operationID: operation.id
            )
        case .guideUpgrade(let payload):
            return try await upgradeGuideResult(
                guideId: payload.guideId,
                subjectMemberId: payload.subjectMemberId,
                toVersion: payload.toVersion,
                expectedSubscriptionUpdatedAt: nil,
                operationID: operation.id
            )
        }
    }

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
            operationID: TodoMutationOperation.makeID()
        )
    }

    func archiveTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await archiveTodo(
            familyId: familyId,
            todoId: todoId,
            expectedUpdatedAt: expectedUpdatedAt,
            operationID: TodoMutationOperation.makeID()
        )
    }

    func restoreTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await restoreTodo(
            familyId: familyId,
            todoId: todoId,
            expectedUpdatedAt: expectedUpdatedAt,
            operationID: TodoMutationOperation.makeID()
        )
    }

    func hardDeleteExpiredTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        try await hardDeleteExpiredTodo(
            familyId: familyId,
            todoId: todoId,
            expectedUpdatedAt: expectedUpdatedAt,
            operationID: TodoMutationOperation.makeID()
        )
    }

    func unsubscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) async throws {
        _ = try await unsubscribeGuideResult(
            guideId: guideId,
            subjectMemberId: subjectMemberId,
            expectedSubscriptionUpdatedAt: expectedSubscriptionUpdatedAt,
            operationID: TodoMutationOperation.makeID()
        )
    }

    func upgradeGuide(
        guideId: String,
        subjectMemberId: String,
        toVersion: Int,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) async throws {
        _ = try await upgradeGuideResult(
            guideId: guideId,
            subjectMemberId: subjectMemberId,
            toVersion: toVersion,
            expectedSubscriptionUpdatedAt: expectedSubscriptionUpdatedAt,
            operationID: TodoMutationOperation.makeID()
        )
    }

    func shiftChain(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws {
        _ = try await shiftChainResult(
            familyId: familyId,
            targetTodoId: targetTodoId,
            affectedTodoIds: affectedTodoIds,
            offset: offset,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId,
            operationID: TodoMutationOperation.makeID()
        )
    }

    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt] {
        try await shiftChainCommitted(
            familyId: familyId,
            targetTodoId: targetTodoId,
            affectedTodoIds: affectedTodoIds,
            offset: offset,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId,
            operationID: TodoMutationOperation.makeID()
        )
    }

    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws -> [Todo] {
        let payload = TodoCustomTodoCreatePayload(
            title: request.title,
            memberIds: request.memberIds,
            subjectKind: request.subjectKind,
            guideId: request.guideId,
            windowStart: request.windowStart,
            windowEnd: request.windowEnd,
            precision: request.precision,
            dueAt: request.dueAt,
            actorMemberId: request.actorMemberId
        )
        let receipt = try await createCustomTodoReceipt(
            familyId: familyId,
            payload: payload,
            operationID: TodoMutationOperation.makeID()
        )
        return receipt.todos
    }

    private func transitionTodoStatus(
        familyId: String,
        todoId: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date,
        operationID: String
    ) async throws -> TodoMutationResult {
        try await call(
            "transitionTodoStatus",
            [
                "operationId": operationID,
                "todoId": todoId,
                "targetStatus": targetStatus.rawValue,
                "expectedUpdatedAt": iso(expectedUpdatedAt)
            ]
        )
    }

    private func archiveTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date,
        operationID: String
    ) async throws -> TodoMutationResult {
        try await call(
            "archiveTodo",
            [
                "operationId": operationID,
                "todoId": todoId,
                "expectedUpdatedAt": iso(expectedUpdatedAt)
            ]
        )
    }

    private func restoreTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date,
        operationID: String
    ) async throws -> TodoMutationResult {
        try await call(
            "restoreTodo",
            [
                "operationId": operationID,
                "todoId": todoId,
                "expectedUpdatedAt": iso(expectedUpdatedAt)
            ]
        )
    }

    private func hardDeleteExpiredTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date,
        operationID: String
    ) async throws -> TodoMutationResult {
        try await call(
            "hardDeleteExpiredTodo",
            [
                "operationId": operationID,
                "todoId": todoId,
                "expectedUpdatedAt": iso(expectedUpdatedAt)
            ]
        )
    }

    private func unsubscribeGuideResult(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date?,
        operationID: String
    ) async throws -> TodoMutationResult {
        try await call(
            "unsubscribeGuide",
            [
                "operationId": operationID,
                "guideId": guideId,
                "subjectMemberId": subjectMemberId,
                "expectedSubscriptionUpdatedAt":
                    expectedSubscriptionUpdatedAt.map { iso($0) as Any } ?? NSNull()
            ]
        )
    }

    private func upgradeGuideResult(
        guideId: String,
        subjectMemberId: String,
        toVersion: Int,
        expectedSubscriptionUpdatedAt: Date?,
        operationID: String
    ) async throws -> TodoMutationResult {
        try await call(
            "upgradeGuide",
            [
                "operationId": operationID,
                "guideId": guideId,
                "subjectMemberId": subjectMemberId,
                "toVersion": toVersion,
                "expectedSubscriptionUpdatedAt":
                    expectedSubscriptionUpdatedAt.map { iso($0) as Any } ?? NSNull()
            ]
        )
    }

    private func shiftChainResult(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date],
        operationID: String
    ) async throws -> TodoMutationResult {
        guard let receipt = try await shiftChainCommitted(
            familyId: familyId,
            targetTodoId: targetTodoId,
            affectedTodoIds: affectedTodoIds,
            offset: offset,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId,
            operationID: operationID
        ).first else {
            throw TodoLifecycleAPIError.schema("Missing chain mutation receipt")
        }
        return TodoMutationResult(
            updatedAt: receipt.updatedAt,
            activityId: nil,
            acknowledgedAt: receipt.acknowledgedAt,
            todos: receipt.todos
        )
    }

    private func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date],
        operationID: String
    ) async throws -> [TodoLifecycleMutationReceipt] {
        let ids = Array(Set(affectedTodoIds + [targetTodoId])).sorted()
        guard !ids.isEmpty, ids.contains(targetTodoId),
              Set(expectedUpdatedAtByTodoId.keys) == Set(ids) else {
            throw TodoLifecycleAPIError.invalidRequest("Incomplete chain scope")
        }
        guard offset.era == nil,
              offset.hour == nil,
              offset.minute == nil,
              offset.second == nil,
              offset.nanosecond == nil,
              offset.weekday == nil,
              offset.weekdayOrdinal == nil,
              offset.weekOfMonth == nil,
              offset.quarter == nil,
              offset.yearForWeekOfYear == nil,
              offset.calendar == nil,
              offset.timeZone == nil,
              offset.isLeapMonth != true else {
            throw TodoLifecycleAPIError.invalidRequest("Unsupported shift components")
        }
        let intent: [String: Any] = [
            "kind": "relativeOffset",
            "offset": [
                "day": offset.day ?? 0,
                "month": offset.month ?? 0,
                "year": offset.year ?? 0,
                "week_of_year": offset.weekOfYear ?? 0
            ]
        ]
        return try await committedCall(
            "commitChainShift",
            [
                "operationId": operationID,
                "targetTodoId": targetTodoId,
                "chainIntent": intent,
                "expectedUpdatedAtByTodoId": expectedUpdatedAtByTodoId.mapValues(iso)
            ]
        )
    }

    private func createCustomTodoResult(
        familyId: String,
        payload: TodoCustomTodoCreatePayload,
        operationID: String
    ) async throws -> TodoMutationResult {
        let receipt = try await createCustomTodoReceipt(
            familyId: familyId,
            payload: payload,
            operationID: operationID
        )
        return TodoMutationResult(
            updatedAt: receipt.updatedAt,
            activityId: nil,
            acknowledgedAt: receipt.acknowledgedAt,
            todos: receipt.todos
        )
    }

    private func createCustomTodoReceipt(
        familyId: String,
        payload: TodoCustomTodoCreatePayload,
        operationID: String
    ) async throws -> TodoLifecycleMutationReceipt {
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId,
            title: payload.title,
            memberIds: payload.memberIds,
            subjectKind: payload.subjectKind,
            guideId: payload.guideId,
            windowStart: payload.windowStart,
            windowEnd: payload.windowEnd,
            precision: payload.precision,
            actorMemberId: payload.actorMemberId
        )
        guard let receipt = try await committedCall(
            "createCustomTodos",
            [
                "operationId": operationID,
                "title": payload.title,
                "memberIds": payload.memberIds,
                "subjectKind": payload.subjectKind.rawValue,
                "guideId": payload.guideId.map { $0 as Any } ?? NSNull(),
                "windowStart": payload.windowStart,
                "windowEnd": payload.windowEnd,
                "precision": payload.precision.rawValue,
                "dueAt": payload.dueAt.map { iso($0) as Any } ?? NSNull()
            ],
            snapshotKey: "createdTodos"
        ).first else {
            throw TodoLifecycleAPIError.schema("Missing custom Todo creation receipt")
        }
        return receipt
    }
}
