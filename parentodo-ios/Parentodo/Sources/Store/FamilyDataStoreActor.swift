import Foundation

/// Pure rules for the optimistic row overlay.
enum TodoMutationProjectionPolicy {
    static func belongsToActor(
        _ operation: TodoMutationOperation,
        actorUID: String?
    ) -> Bool {
        guard let actorUID, !actorUID.isEmpty else { return false }
        return operation.actorUID == actorUID
    }

    static func rejectsExpiredCapture(
        _ operation: TodoMutationOperation,
        now: Date
    ) -> Bool {
        guard operation.type == .customTodoCreate,
              let today = operation.customTodoCreatePayload?.today,
              let captured = CivilDatePolicy.parse(today),
              let current = CivilDatePolicy.parse(now.isoDateString),
              let age = CivilDatePolicy.calendar.dateComponents(
                  [.day],
                  from: captured,
                  to: current
              ).day else { return false }
        return age > 2
    }

    static func projects(
        _ operation: TodoMutationOperation,
        actorUID: String?,
        now: Date
    ) -> Bool {
        belongsToActor(operation, actorUID: actorUID)
            && !rejectsExpiredCapture(operation, now: now)
    }
}

// MARK: - Todo mutation actor resolution

extension FamilyDataStore {
    func currentActorMemberId() throws -> String {
        guard let currentUserId else {
            throw actorResolutionError(
                code: 2,
                message: AppStrings.family(
                    "store.error.actor_user_missing",
                    defaultValue: "Unable to save this Todo change because the signed-in user is missing."
                )
            )
        }
        return try actorMemberId(for: currentUserId)
    }

    func actorMemberId(for userId: String) throws -> String {
        guard let memberId = parentMembers.first(where: { $0.userId == userId })?.id else {
            throw actorResolutionError(
                code: 3,
                message: AppStrings.family(
                    "store.error.actor_member_missing",
                    defaultValue: "Unable to save this Todo change because the active parent member is missing."
                )
            )
        }
        return memberId
    }

    private func actorResolutionError(code: Int, message: String) -> NSError {
        NSError(
            domain: "FamilyDataStore",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
struct GuideOperationProjection: Sendable {
    let operationID: String
    let subscriptionID: String
    let todos: [Todo]
}

extension FamilyDataStore {
    func mergedTodos(
        authoritativeTodos: [Todo],
        operations: [TodoMutationOperation]
    ) -> [Todo] {
        let now = Date()
        let projections = guideOperationProjections(
            from: operations,
            actorUID: currentUserId,
            now: now
        )
        let authoritativeByID = authoritativeTodos.reduce(into: [String: Todo]()) { rows, todo in
            rows[todo.id] = todo
        }
        let authoritativeSubscriptionIDs = Set(
            authoritativeTodos.compactMap(\.subscriptionId)
        )
        var merged = authoritativeTodos
        var visibleIDs = Set(authoritativeByID.keys)
        var visibleOperationIDs: Set<String> = []

        for projection in projections {
            guard visibleOperationIDs.insert(projection.operationID).inserted,
                  !isAuthoritative(
                    projection,
                    todosByID: authoritativeByID,
                    subscriptionIDs: authoritativeSubscriptionIDs
                  ) else {
                continue
            }
            for todo in projection.todos where visibleIDs.insert(todo.id).inserted {
                merged.append(todo)
            }
        }

        // A custom Todo exists only as a queued operation until the server writes its document.
        // Projecting it here puts the row on screen on the tap, not the commit; the authoritative
        // document replaces it by shared document id once it lands.
        appendCustomTodoProjections(
            from: operations,
            actorUID: currentUserId,
            to: &merged,
            visibleIDs: &visibleIDs,
            visibleOperationIDs: &visibleOperationIDs
        )
        return merged
    }

    private func appendCustomTodoProjections(
        from operations: [TodoMutationOperation],
        actorUID: String?,
        to merged: inout [Todo],
        visibleIDs: inout Set<String>,
        visibleOperationIDs: inout Set<String>
    ) {
        let now = Date()
        for operation in operations {
            guard Self.projectsCustomTodoCreate(operation),
                  TodoMutationProjectionPolicy.projects(
                      operation,
                      actorUID: actorUID,
                      now: now
                  ) else { continue }
            guard visibleOperationIDs.insert(operation.id).inserted else { continue }
            for plan in customTodoPlans(for: operation) where visibleIDs.insert(plan.todoId).inserted {
                merged.append(customTodoRow(plan))
            }
        }
    }

    /// Custom Todo ids that exist only as an operation — the server has not written their
    /// document yet. Lifecycle mutations have to wait for the server document, exactly like a
    /// guide-projected row that is still saving. An acknowledged operation stays in the family's
    /// queue after its write, so the committed document is what ends the wait.
    var pendingCustomTodoCreateTodoIds: Set<String> {
        let committedIDs = Set(
            authoritativeTodos.filter { $0.updatedAt != nil }.map(\.id)
        )
        let projectedIDs = mutationOperations
            .filter(Self.projectsCustomTodoCreate)
            .flatMap { customTodoPlans(for: $0).map(\.todoId) }
        return Set(projectedIDs).subtracting(committedIDs)
    }

    /// A custom Todo that still exists only as an operation has no server document yet, so
    /// any mutation against it would fail at the server. Report the same still-saving state a
    /// guide projection gets from `mutationReadiness`.
    func requireCommittedCustomTodo(_ todoId: String) -> Bool {
        guard pendingCustomTodoCreateTodoIds.contains(todoId) else { return true }
        lastError = Self.customTodoStillSavingMessage
        return false
    }

    static let customTodoStillSavingMessage =
        "This Todo is still saving. Please wait until it has been saved."

    private static func projectsCustomTodoCreate(_ operation: TodoMutationOperation) -> Bool {
        guard operation.type == .customTodoCreate, operation.customTodoCreatePayload != nil else {
            return false
        }
        switch operation.state {
        case .queued, .acknowledged: return true
        case .rejected: return false
        }
    }

    private func customTodoPlans(for operation: TodoMutationOperation) -> [CustomTodoDocumentPlan] {
        guard let payload = operation.customTodoCreatePayload else { return [] }
        return CustomTodoDocumentBuilder.plans(
            operationId: operation.id,
            payload: payload,
            window: CustomTodoResolvedWindow(
                windowStart: payload.windowStart,
                windowEnd: payload.windowEnd,
                precision: payload.precision,
                dueAt: payload.dueAt
            )
        )
    }

    private func customTodoRow(_ plan: CustomTodoDocumentPlan) -> Todo {
        Todo(
            id: plan.todoId,
            title: plan.title,
            subjectKindOverride: plan.subjectKind,
            subjectMemberIdOverride: plan.subjectMemberId,
            sortOrder: CustomTodoDocumentBuilder.sortOrder,
            windowStart: plan.windowStart,
            windowEnd: plan.windowEnd,
            precision: plan.precision,
            dueAt: plan.dueAt,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    nonisolated static func terminalOperationKey(
        for operation: TodoMutationOperation
    ) -> (key: String, defaultValue: String) {
        switch operation.type {
        case .customTodoCreate:
            return ("store.custom_todo.error.save_failed", "The Todo could not be saved.")
        case .guideCreate, .guideUnsubscribe, .guideUpgrade:
            return switch operation.lastErrorCode {
            case .stale:
                ("store.guide.error.stale", "The Guide was not added because the family data changed.")
            case .invalidRequest, .schema:
                ("store.guide.error.invalid_request", "The Guide could not be added.")
            case .permissionDenied:
                ("store.guide.error.permission_denied", "The Guide was not added because permission was denied.")
            case .notFound:
                ("store.guide.error.not_found", "The Guide could not be added because its data is no longer available.")
            case .unauthenticated:
                ("store.guide.error.unauthenticated", "The Guide was not added because you are signed out.")
            case .network, .server, .none:
                ("store.guide.error.invalid_request", "The Guide could not be added.")
            }
        case .statusTransition, .scheduleShift, .softDeleteTodo, .archiveTodo, .restoreTodo,
             .undoDeleteTodo, .permanentlyDeleteTodo:
            return switch operation.lastErrorCode {
            case .stale:
                ("store.todo.error.stale", "The Todo was not saved because the family data changed.")
            case .invalidRequest, .schema:
                ("store.todo.error.invalid_request", "The Todo could not be saved.")
            case .permissionDenied:
                ("store.todo.error.permission_denied", "The Todo was not saved because permission was denied.")
            case .notFound:
                ("store.todo.error.not_found", "The Todo could not be saved because it is no longer available.")
            case .unauthenticated:
                ("store.todo.error.unauthenticated", "The Todo was not saved because you are signed out.")
            case .network, .server, .none:
                ("store.todo.error.invalid_request", "The Todo could not be saved.")
            }
        }
    }

    nonisolated static func terminalOperationMessage(for operation: TodoMutationOperation) -> String {
        let entry = terminalOperationKey(for: operation)
        return AppStrings.family(entry.key, defaultValue: entry.defaultValue)
    }

    private func guideOperationProjections(
        from operations: [TodoMutationOperation],
        actorUID: String?,
        now: Date
    ) -> [GuideOperationProjection] {
        let inactiveSubscriptionIDs = Set(
            activeGuides.flatMap(\.guideSubscriptions)
                .filter { $0.unsubscribedAt != nil }
                .map(\.id)
        )
        return operations
            .filter {
                $0.projectsGuideTodos && TodoMutationProjectionPolicy.projects(
                    $0,
                    actorUID: actorUID,
                    now: now
                )
            }
            .sorted {
                $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
            }
            .compactMap { operation in
                guard let payload = operation.guideCreatePayload,
                      !inactiveSubscriptionIDs.contains(payload.subscriptionId) else { return nil }
                return GuideOperationProjection(
                    operationID: operation.id,
                    subscriptionID: payload.subscriptionId,
                    todos: payload.todos
                )
            }
    }

    private func isAuthoritative(
        _ projection: GuideOperationProjection,
        todosByID: [String: Todo],
        subscriptionIDs: Set<String>
    ) -> Bool {
        guard subscriptionIDs.contains(projection.subscriptionID) else { return false }
        return projection.todos.allSatisfy {
            todosByID[$0.id]?.subscriptionId == projection.subscriptionID
        }
    }
}
