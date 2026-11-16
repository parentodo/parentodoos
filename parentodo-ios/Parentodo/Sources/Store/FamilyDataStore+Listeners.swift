import Foundation

extension FamilyDataStore {
    // MARK: - Load

    func loadIfNeeded(uid: String) async {
        guard !isLoaded || currentUserId != uid else { return }
        let generation = beginFamilyContextLoad(uid: uid)
        do {
            guard let familyId = try await userRepo.fetchFamilyId(uid: uid),
                  isCurrentFamilyContext(
                    familyId: nil,
                    uid: uid,
                    generation: generation
                  ) else { return }

            try await activateFamilyContext(familyId: familyId, uid: uid, generation: generation)
        } catch {
            guard familyContextGeneration == generation, currentUserId == uid else { return }
            lastError = error.localizedDescription
            CrashLogger.debugLog("[FamilyDataStore] load error: \(error)")
        }
    }

    func retryLoad(uid: String) async {
        lastError = nil
        isLoaded = false
        await loadIfNeeded(uid: uid)
    }

    /// Loads a newly created or joined family's actor context before mutations.
    /// The operation is throwing so onboarding can surface preparation failures.
    func prepareFamilyContext(familyId: String, uid: String) async throws {
        let generation = beginFamilyContextLoad(uid: uid)
        try await activateFamilyContext(familyId: familyId, uid: uid, generation: generation)
    }

    private func activateFamilyContext(familyId: String, uid: String, generation: Int) async throws {
        guard isCurrentFamilyContext(familyId: nil, uid: uid, generation: generation) else { return }
        self.familyId = familyId
        startTodosListener(familyId: familyId, generation: generation)
        startMutationOperationsListener(familyId: familyId, generation: generation)
        let data = try await loadFamilyData(familyId: familyId)
        guard isCurrentFamilyContext(familyId: familyId, uid: uid, generation: generation) else { return }
        members = data.members
        activeGuides = data.guides
        supplementAvailableGuides()
        isLoaded = true
        Task { [weak self] in await self?.backfillBirthCivilDates(familyId: familyId) }
    }

    private func startTodosListener(familyId: String, generation: Int) {
        let handle = todoRepo.listenToTodos(
            familyId: familyId,
            onChange: { [weak self] newTodos in
                guard let self, isCurrentFamilyContext(
                    familyId: familyId,
                    uid: currentUserId,
                    generation: generation
                ) else { return }
                replaceAuthoritativeTodos(newTodos)
            },
            onListenerEvent: { [weak self] event in
                guard let self, isCurrentFamilyContext(
                    familyId: familyId,
                    uid: currentUserId,
                    generation: generation
                ) else { return }
                handleTodosListenerEvent(event)
            }
        )
        todosListenerHandle = handle
    }

    private func startMutationOperationsListener(familyId: String, generation: Int) {
        // The first snapshot is the queue's history, so its rejections are not new alerts.
        var isSessionBaseline = true
        mutationOperationsListenerHandle = todoRepo.listenToOperations(
            familyId: familyId,
            onChange: { [weak self] operations in
                guard let self, isCurrentFamilyContext(
                    familyId: familyId,
                    uid: currentUserId,
                    generation: generation
                ) else { return }
                let alertsTerminalOperations = !isSessionBaseline
                isSessionBaseline = false
                replaceMutationOperations(
                    operations,
                    alertsTerminalOperations: alertsTerminalOperations
                )
            }
        )
    }

    private func beginFamilyContextLoad(uid: String) -> Int {
        resetSession()
        currentUserId = uid
        return familyContextGeneration
    }

    private func isCurrentFamilyContext(familyId: String?, uid: String?, generation: Int) -> Bool {
        familyContextGeneration == generation
            && self.familyId == familyId
            && currentUserId == uid
    }

    private func replaceAuthoritativeTodos(_ newTodos: [Todo]) {
        permanentDeleteOwners = [:]
        authoritativeTodos = newTodos
        refreshTodos()
    }

    private func replaceMutationOperations(
        _ operations: [TodoMutationOperation],
        alertsTerminalOperations: Bool
    ) {
        mutationOperations = operations
        for operation in operations where operation.state == .rejected {
            guard reportedTerminalOperationIDs.insert(operation.id).inserted else { continue }
            guard alertsTerminalOperations else { continue }
            let message = Self.terminalOperationMessage(for: operation)
            switch operation.type {
            case .guideCreate, .guideUnsubscribe, .guideUpgrade:
                lastError = message
            case .customTodoCreate, .statusTransition, .scheduleShift, .softDeleteTodo,
                 .archiveTodo, .restoreTodo, .undoDeleteTodo, .permanentlyDeleteTodo:
                publishMutationFailure(message)
            }
        }
        refreshTodos()
    }

    /// TodoRepository publishes only after both Todo and Guide subscription listener
    /// snapshots are initialized. Keeping a queued projection until this merged
    /// authoritative snapshot contains every deterministic Todo prevents listener-order
    /// flicker and preserves one visible Todo per document ID.
    private func refreshTodos() {
        var merged = mergedTodos(
            authoritativeTodos: authoritativeTodos,
            operations: mutationOperations
        )
        reapplyOptimisticTodoMutations(&merged)
        todos = merged
    }

    private func handleTodosListenerEvent(_ event: TodoListenerEvent) {
        switch event {
        case .failed(let projection, let message):
            lastError = message
            setListenerFailure(true, for: projection)
        case .recovered(let projection):
            setListenerFailure(false, for: projection)
            if !todosListenerFailed && !subscriptionsListenerFailed
                && reportedTerminalOperationIDs.isEmpty {
                lastError = nil
            }
        }
    }

    private func setListenerFailure(_ failed: Bool, for projection: TodoListenerProjection) {
        if projection == .todos { todosListenerFailed = failed } else { subscriptionsListenerFailed = failed }
    }

    private func loadFamilyData(familyId: String) async throws -> (
        members: [FamilyMemberInfo],
        guides: [GuideRecord]
    ) {
        async let fetchedMembers = fetchMembers(familyId: familyId)
        async let fetchedGuides = todoRepo.fetchGuides(familyId: familyId)
        return try await (fetchedMembers, fetchedGuides)
    }

    private func supplementAvailableGuides() {
        let loadedIds = Set(availableGuides.map(\.id))
        for record in activeGuides where !loadedIds.contains(record.sourceGuideId) {
            if let guide = GuideLoader.load(id: record.sourceGuideId) { availableGuides.append(guide) } else {
                CrashLogger.debugLog(
                    "[FamilyDataStore] cross-region guide not in bundle: \(record.sourceGuideId)"
                )
            }
        }
        if availableGuides.count > loadedIds.count {
            availableGuides.sort { $0.id < $1.id }
        }
    }

    private func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        return try await todoRepo.fetchMembers(familyId: familyId)
    }
}
