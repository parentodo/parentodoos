import Foundation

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
        let projections = guideOperationProjections(from: operations)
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
            to: &merged,
            visibleIDs: &visibleIDs,
            visibleOperationIDs: &visibleOperationIDs
        )
        return merged
    }

    private func appendCustomTodoProjections(
        from operations: [TodoMutationOperation],
        to merged: inout [Todo],
        visibleIDs: inout Set<String>,
        visibleOperationIDs: inout Set<String>
    ) {
        for operation in operations where Self.projectsCustomTodoCreate(operation) {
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

    func terminalOperationMessage(for operation: TodoMutationOperation) -> String {
        if operation.type == .customTodoCreate {
            return AppStrings.family(
                "store.custom_todo.error.save_failed",
                defaultValue: "The Todo could not be saved."
            )
        }
        return switch operation.lastErrorCode {
        case .stale:
            AppStrings.family(
                "store.guide.error.stale",
                defaultValue: "The Guide was not added because the family data changed."
            )
        case .invalidRequest, .schema:
            AppStrings.family("store.guide.error.invalid_request", defaultValue: "The Guide could not be added.")
        case .permissionDenied:
            AppStrings.family(
                "store.guide.error.permission_denied",
                defaultValue: "The Guide was not added because permission was denied."
            )
        case .notFound:
            AppStrings.family(
                "store.guide.error.not_found",
                defaultValue: "The Guide could not be added because its data is no longer available."
            )
        case .unauthenticated:
            AppStrings.family(
                "store.guide.error.unauthenticated",
                defaultValue: "The Guide was not added because you are signed out."
            )
        case .network, .server, .none:
            AppStrings.family("store.guide.error.invalid_request", defaultValue: "The Guide could not be added.")
        }
    }

    private func guideOperationProjections(
        from operations: [TodoMutationOperation]
    ) -> [GuideOperationProjection] {
        operations
            .filter(\.projectsGuideTodos)
            .sorted {
                $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
            }
            .compactMap { operation in
                guard let payload = operation.guideCreatePayload else { return nil }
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
