import Foundation

@MainActor
extension TodoLifecycleAPIClientRepository {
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
            return try await shiftChainResult(
                familyId: operation.familyId,
                targetTodoId: operation.todoId,
                affectedTodoIds: payload.affectedTodoIds,
                offset: payload.offset,
                expectedUpdatedAtByTodoId: payload.expectedUpdatedAtByTodoId
            )
        }
    }
    private func shiftChainResult(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> TodoMutationResult {
        guard let receipt = try await shiftChainCommitted(
            familyId: familyId,
            targetTodoId: targetTodoId,
            affectedTodoIds: affectedTodoIds,
            offset: offset,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
        ).first else {
            throw TodoLifecycleAPIError.schema("Missing chain mutation receipt")
        }
        return TodoMutationResult(
            updatedAt: receipt.updatedAt,
            activityId: nil,
            acknowledgedAt: receipt.acknowledgedAt
        )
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

    func subscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) async throws {
        _ = try await call(
            "subscribeGuide",
            [
                "guideId": guideId,
                "subjectMemberId": subjectMemberId,
                "expectedSubscriptionUpdatedAt": expectedSubscriptionUpdatedAt.map { iso($0) as Any } ?? NSNull()
            ]
        )
    }

    func resubscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) async throws {
        _ = try await call(
            "resubscribeGuide",
            [
                "guideId": guideId,
                "subjectMemberId": subjectMemberId,
                "expectedSubscriptionUpdatedAt": expectedSubscriptionUpdatedAt.map { iso($0) as Any } ?? NSNull()
            ]
        )
    }

    func unsubscribeGuide(
        guideId: String,
        subjectMemberId: String,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) async throws {
        _ = try await call(
            "unsubscribeGuide",
            [
                "guideId": guideId,
                "subjectMemberId": subjectMemberId,
                "expectedSubscriptionUpdatedAt": expectedSubscriptionUpdatedAt.map { iso($0) as Any } ?? NSNull()
            ]
        )
    }

    func upgradeGuide(
        guideId: String,
        subjectMemberId: String,
        toVersion: Int,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) async throws {
        _ = try await call(
            "upgradeGuide",
            [
                "guideId": guideId,
                "subjectMemberId": subjectMemberId,
                "toVersion": toVersion,
                "expectedSubscriptionUpdatedAt": expectedSubscriptionUpdatedAt.map { iso($0) as Any } ?? NSNull()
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
        _ = try await shiftChainResult(
            familyId: familyId,
            targetTodoId: targetTodoId,
            affectedTodoIds: affectedTodoIds,
            offset: offset,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
        )
    }

    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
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
                "day": offset.day ?? 0, "month": offset.month ?? 0,
                "year": offset.year ?? 0, "week_of_year": offset.weekOfYear ?? 0
            ]
        ]
        return try await committedCall(
            "commitChainShift",
            ["targetTodoId": targetTodoId, "chainIntent": intent,
             "expectedUpdatedAtByTodoId": expectedUpdatedAtByTodoId.mapValues(iso)]
        )
    }

    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws -> [Todo] {
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId, title: request.title, memberIds: request.memberIds,
            subjectKind: request.subjectKind, guideId: request.guideId,
            windowStart: request.windowStart, windowEnd: request.windowEnd,
            precision: request.precision, actorMemberId: request.actorMemberId
        )
        let receipts = try await committedCall("createCustomTodos", [
            "operationId": UUID().uuidString, "title": request.title,
            "memberIds": request.memberIds, "subjectKind": request.subjectKind.rawValue,
            "guideId": request.guideId.map { $0 as Any } ?? NSNull(),
            "windowStart": request.windowStart, "windowEnd": request.windowEnd,
            "precision": request.precision.rawValue,
            "dueAt": request.dueAt.map { iso($0) as Any } ?? NSNull()
        ], snapshotKey: "createdTodos")
        return receipts.flatMap(\.todos)
    }
}
