import Foundation

@MainActor
extension TodoLifecycleAPIClientRepository {
    func validateChainShift(
        _ request: TodoLifecycleChainShiftRequest
    ) throws {
        let ids = Array(Set(request.affectedTodoIDs + [request.targetTodoID])).sorted()
        guard !ids.isEmpty,
              ids.contains(request.targetTodoID),
              Set(request.expectedUpdatedAtByTodoID.keys) == Set(ids) else {
            throw TodoLifecycleAPIError.invalidRequest("Incomplete chain scope")
        }
        guard supportsRelativeOffset(request.offset) else {
            throw TodoLifecycleAPIError.invalidRequest("Unsupported shift components")
        }
    }

    func shiftIntent(for offset: DateComponents) -> [String: Any] {
        [
            "kind": "relativeOffset",
            "offset": [
                "day": offset.day ?? 0,
                "month": offset.month ?? 0,
                "year": offset.year ?? 0,
                "week_of_year": offset.weekOfYear ?? 0
            ]
        ]
    }

    func validateCustomTodo(
        _ request: TodoCustomTodoRequest,
        context: TodoLifecycleOperationContext
    ) throws {
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: context.familyID ?? "",
            request: request
        )
    }

    func customTodoValues(
        _ payload: TodoCustomTodoCreatePayload,
        context: TodoLifecycleOperationContext
    ) -> [String: Any] {
        var values: [String: Any] = [
            "operationId": context.operationID,
            "title": payload.title,
            "memberIds": payload.memberIds,
            "subjectKind": payload.subjectKind.rawValue,
            "guideId": payload.guideId.map { $0 as Any } ?? NSNull(),
            "dueAt": payload.dueAt.map { iso($0) as Any } ?? NSNull()
        ]
        if payload.selection == nil {
            values["windowStart"] = payload.windowStart
            values["windowEnd"] = payload.windowEnd
            values["precision"] = payload.precision.rawValue
        }
        if let selection = payload.selection {
            values["selection"] = selection.jsonValues
        }
        if let today = payload.today {
            values["today"] = today
        }
        if let firstWeekday = payload.firstWeekday {
            values["firstWeekday"] = firstWeekday
        }
        return values
    }

    func mutationResult(
        from receipt: TodoLifecycleMutationReceipt
    ) -> TodoMutationResult {
        TodoMutationResult(
            updatedAt: receipt.updatedAt,
            activityId: nil,
            acknowledgedAt: receipt.acknowledgedAt,
            todos: receipt.todos
        )
    }

    private func supportsRelativeOffset(_ offset: DateComponents) -> Bool {
        [
            offset.era == nil,
            supportsClockComponents(offset),
            supportsWeekComponents(offset),
            supportsCalendarContext(offset)
        ].allSatisfy { $0 }
    }

    private func supportsClockComponents(_ offset: DateComponents) -> Bool {
        offset.hour == nil && offset.minute == nil && offset.second == nil &&
            offset.nanosecond == nil
    }

    private func supportsWeekComponents(_ offset: DateComponents) -> Bool {
        offset.weekday == nil && offset.weekdayOrdinal == nil &&
            offset.weekOfMonth == nil && offset.quarter == nil
    }

    private func supportsCalendarContext(_ offset: DateComponents) -> Bool {
        offset.yearForWeekOfYear == nil && offset.calendar == nil &&
            offset.timeZone == nil && offset.isLeapMonth != true
    }
}
