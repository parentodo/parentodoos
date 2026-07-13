import Foundation

extension FamilyDataStore {
    // MARK: - Load

    func loadIfNeeded(uid: String) async {
        guard !isLoaded else { return }
        do {
            currentUserId = uid
            guard let familyId = try await ensureFamilyId(for: uid) else { return }

            try await prepareFamilyContext(familyId: familyId, uid: uid)
        } catch {
            lastError = error.localizedDescription
            CrashLogger.debugLog("[FamilyDataStore] load error: \(error)")
        }
    }

    /// Loads a newly created or joined family's actor context before mutations.
    /// The operation is throwing so onboarding can surface preparation failures.
    func prepareFamilyContext(familyId: String, uid: String) async throws {
        currentUserId = uid
        self.familyId = familyId
        startTodosListenerIfNeeded(familyId: familyId)
        startMutationOperationsListenerIfNeeded(familyId: familyId)
        try await loadFamilyData(familyId: familyId)
        isLoaded = true
    }

    private func ensureFamilyId(for uid: String) async throws -> String? {
        if familyId == nil { familyId = try await userRepo.fetchFamilyId(uid: uid) }
        return familyId
    }

    private func startTodosListenerIfNeeded(familyId: String) {
        guard todosListenerHandle == nil else { return }

        let handle = todoRepo.listenToTodos(
            familyId: familyId,
            onChange: { [weak self] newTodos in self?.replaceAuthoritativeTodos(newTodos) },
            onListenerEvent: { [weak self] event in self?.handleTodosListenerEvent(event) }
        )
        todosListenerHandle = handle
    }

    private func startMutationOperationsListenerIfNeeded(familyId: String) {
        guard mutationOperationsListenerHandle == nil else { return }
        mutationOperationsListenerHandle = todoRepo.listenToOperations(
            familyId: familyId,
            onChange: { [weak self] operations in self?.replaceMutationOperations(operations) }
        )
    }

    private func replaceAuthoritativeTodos(_ newTodos: [Todo]) {
        authoritativeTodos = newTodos
        refreshTodos()
    }

    private func replaceMutationOperations(_ operations: [TodoMutationOperation]) {
        mutationOperations = operations
        for operation in operations where operation.state == .rejected {
            guard reportedTerminalOperationIDs.insert(operation.id).inserted else { continue }
            lastError = terminalOperationMessage(for: operation)
        }
        refreshTodos()
    }

    /// TodoRepository publishes only after both Todo and Guide subscription listener
    /// snapshots are initialized. Keeping a queued projection until this merged
    /// authoritative snapshot contains every deterministic Todo prevents listener-order
    /// flicker and preserves one visible Todo per document ID.
    private func refreshTodos() {
        todos = mergedTodos(
            authoritativeTodos: authoritativeTodos,
            operations: mutationOperations
        )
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

    private func loadFamilyData(familyId: String) async throws {
        async let fetchedMembers = fetchMembers(familyId: familyId)
        async let fetchedGuides = todoRepo.fetchGuides(familyId: familyId)
        members = try await fetchedMembers
        activeGuides = try await fetchedGuides
        supplementAvailableGuides()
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
