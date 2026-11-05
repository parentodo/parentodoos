import Foundation

// MARK: - Todo mutation actor resolution

extension FamilyDataStore {
    func currentActorMemberId() throws -> String {
        guard let currentUserId else {
            throw actorResolutionError(
                code: 2,
                message: AppStrings.localized(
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
                message: AppStrings.localized(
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
        return merged
    }

    func terminalOperationMessage(for operation: TodoMutationOperation) -> String {
        switch operation.lastErrorCode {
        case .stale:
            AppStrings.localized(
                "store.guide.error.stale",
                defaultValue: "The Guide was not added because the family data changed."
            )
        case .invalidRequest, .schema:
            AppStrings.localized(
                "store.guide.error.invalid_request",
                defaultValue: "The Guide could not be added."
            )
        case .permissionDenied:
            AppStrings.localized(
                "store.guide.error.permission_denied",
                defaultValue: "The Guide was not added because permission was denied."
            )
        case .notFound:
            AppStrings.localized(
                "store.guide.error.not_found",
                defaultValue: "The Guide could not be added because its data is no longer available."
            )
        case .unauthenticated:
            AppStrings.localized(
                "store.guide.error.unauthenticated",
                defaultValue: "The Guide was not added because you are signed out."
            )
        case .network, .server, .none:
            AppStrings.localized(
                "store.guide.error.invalid_request",
                defaultValue: "The Guide could not be added."
            )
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
