import Foundation
enum TodoListenerProjection: Sendable, Equatable {
    case todos
    case guideSubscriptions
}

enum TodoListenerEvent: Sendable {
    case failed(projection: TodoListenerProjection, message: String)
    case recovered(projection: TodoListenerProjection)
}

@MainActor
protocol TodoServerMutationAPI: Sendable {
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult
}

enum TodoRepositoryMutationError: Error, Sendable {
    case storeUnavailable
    case unsupportedServerAuthoritativeMutation
    case invalidPayload
}

@MainActor
protocol TodoRepositoryProtocol: Sendable {
    func createFromGuide(familyId: String, guide: Guide, memberId: String, anchorDate: Date, actorMemberId: String) async throws
    func fetchTodos(familyId: String) async throws -> [Todo]
    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo]
    func fetchActivityFeed(familyId: String, startDate: Date, endDate: Date, limit: Int) async throws -> [TodoActivity]
    func fetchGuides(familyId: String) async throws -> [GuideRecord]
    func toggleTodoStatus(familyId: String, todoId: String, currentStatus: TodoStatus, actorMemberId: String) async throws
    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws
    func shiftTodosWithChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [Todo]
    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle?
    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void
    ) -> ListenerHandle?
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo]
    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws
    func createCustomTodos(
        familyId: String,
        request: TodoCustomTodoRequest
    ) async throws
    func enqueue(_ operation: TodoMutationOperation) throws
    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation?
    func nextReadyMutation(familyId: String, now: Date) throws -> TodoMutationOperation?
    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult
    func pendingMutationSummary(familyId: String) throws -> TodoMutationPendingSummary
    func clearPendingMutations(familyId: String) throws
}

@MainActor
extension TodoRepository {
    func enqueue(_ operation: TodoMutationOperation) throws {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        try mutationStore.append(operation)
        scheduleMutationDrain(familyId: operation.familyId)
    }

    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        return try mutationStore.nextHead(familyId: familyId, todoId: todoId)
    }

    func nextReadyMutation(familyId: String, now: Date) throws -> TodoMutationOperation? {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        return try mutationStore.nextReady(familyId: familyId, now: now)
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        guard let mutationStore, let serverMutationAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        guard let claimed = try mutationStore.claim(
            id: operation.id,
            familyId: operation.familyId,
            now: Date()
        ) else {
            throw TodoRepositoryMutationError.unsupportedServerAuthoritativeMutation
        }
        do {
            let result = try await serverMutationAPI.apply(claimed)
            try mutationStore.acknowledge(id: claimed.id, result: result)
            return result
        } catch {
            if let retryAt = try persistReplayFailure(
                error,
                id: claimed.id,
                attempt: claimed.attemptCount
            ) {
                scheduleMutationRetry(familyId: claimed.familyId, retryAt: retryAt)
            }
            if case TodoLifecycleAPIError.stale = error {
                try await refetchAfterMutationConflict(familyId: claimed.familyId)
            }
            throw error
        }
    }

    func drainMutations(familyId: String) async {
        guard mutationStore != nil, serverMutationAPI != nil else { return }
        guard beginMutationDrain(familyId: familyId) else { return }
        defer { finishMutationDrain(familyId: familyId) }

        while await drainNextMutation(familyId: familyId) {}
    }

    private func drainNextMutation(familyId: String) async -> Bool {
        let operation: TodoMutationOperation?
        do {
            operation = try claimNextMutation(familyId: familyId)
        } catch {
            assertionFailure("mutation claim failed: \(error)")
            return false
        }

        guard let operation else {
            return consumeMutationWakeRequest(familyId: familyId)
        }
        return await processMutation(operation)
    }

    private func beginMutationDrain(familyId: String) -> Bool {
        var state = mutationDrainStates[familyId] ?? MutationDrainState()
        guard !state.running else {
            state.wakeRequested = true
            mutationDrainStates[familyId] = state
            return false
        }
        state.retryTask?.cancel()
        state.retryTask = nil
        state.retryAt = nil
        state.running = true
        mutationDrainStates[familyId] = state
        return true
    }

    private func finishMutationDrain(familyId: String) {
        var state = mutationDrainStates[familyId] ?? MutationDrainState()
        state.running = false
        if state.wakeRequested {
            state.wakeRequested = false
            mutationDrainStates[familyId] = state
        } else if state.retryTask != nil {
            mutationDrainStates[familyId] = state
        } else {
            mutationDrainStates.removeValue(forKey: familyId)
        }
    }

    private func claimNextMutation(familyId: String) throws -> TodoMutationOperation? {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        return try mutationStore.claimNextReady(familyId: familyId, now: Date())
    }

    private func consumeMutationWakeRequest(familyId: String) -> Bool {
        var state = mutationDrainStates[familyId] ?? MutationDrainState()
        guard state.wakeRequested else { return false }
        state.wakeRequested = false
        mutationDrainStates[familyId] = state
        return true
    }

    private func processMutation(_ operation: TodoMutationOperation) async -> Bool {
        guard let mutationStore, let serverMutationAPI else { return false }
        do {
            let result = try await serverMutationAPI.apply(operation)
            try mutationStore.acknowledge(id: operation.id, result: result)
            return true
        } catch {
            do {
                if let retryAt = try persistReplayFailure(
                    error,
                    id: operation.id,
                    attempt: operation.attemptCount
                ) {
                    scheduleMutationRetry(familyId: operation.familyId, retryAt: retryAt)
                }
            } catch {
                assertionFailure("mutation reconciliation failed: \(error)")
                return false
            }
            guard case TodoLifecycleAPIError.stale = error else { return true }
            do {
                try await refetchAfterMutationConflict(familyId: operation.familyId)
            } catch {
                assertionFailure("mutation refetch failed: \(error)")
                return false
            }
            return true
        }
    }
    private func refetchAfterMutationConflict(familyId: String) async throws {
        if let mutationConflictRefetch {
            try await mutationConflictRefetch(familyId)
        } else {
            _ = try await fetchTodos(familyId: familyId)
        }
    }

    private func persistReplayFailure(
        _ error: Error,
        id: String,
        attempt: Int
    ) throws -> Date? {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        let delay = min(300.0, pow(2.0, Double(max(0, attempt))))
        switch error {
        case let lifecycle as TodoLifecycleAPIError:
            switch lifecycle {
            case .network(let code):
                let retryAt = Date().addingTimeInterval(delay)
                try mutationStore.retry(id: id, code: code, retryAt: retryAt)
                return retryAt
            case .server(let code):
                let retryAt = Date().addingTimeInterval(delay)
                try mutationStore.retry(id: id, code: code, retryAt: retryAt)
                return retryAt
            case .stale:
                try mutationStore.deadLetter(id: id, error: "stale")
            case .invalidRequest(let code):
                try mutationStore.deadLetter(id: id, error: code)
            case .permissionDenied:
                try mutationStore.deadLetter(id: id, error: "permissionDenied")
            case .notFound:
                try mutationStore.deadLetter(id: id, error: "notFound")
            case .schema(let code):
                try mutationStore.deadLetter(id: id, error: code)
            case .unauthenticated:
                try mutationStore.deadLetter(id: id, error: "unauthenticated")
            }
            return nil
        default:
            let retryAt = Date().addingTimeInterval(delay)
            try mutationStore.retry(
                id: id,
                code: String(describing: error),
                retryAt: retryAt
            )
            return retryAt
        }
    }

    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        guard let source = try mutationStore.latestUnresolvedStatus(familyId: familyId, todoId: todoId),
              case .statusTransition(let payload) = source.payload, payload.to == .done else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        let compensation = TodoStatusTransitionPayload(
            from: .done,
            to: .pending,
            actorMemberId: actorMemberId,
            expectedUpdatedAt: source.expectedUpdatedAt
        )
        _ = try mutationStore.supersedeQueuedDoneAndAppendUndo(
            id: source.id,
            compensationPayload: .statusTransition(compensation),
            expectedUpdatedAt: source.expectedUpdatedAt
        )
        scheduleMutationDrain(familyId: familyId)
    }

    func pendingMutationSummary(familyId: String) throws -> TodoMutationPendingSummary {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        return try mutationStore.pendingSummary(familyId: familyId)
    }

    func clearPendingMutations(familyId: String) throws {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        try mutationStore.removeFamily(familyId: familyId)
    }
}
