@preconcurrency import FirebaseFirestore

private struct TodoSubscriptionProjection {
    let activeGenerationBySubscription: [String: ActiveGuideGeneration]
    let inactiveSubscriptionIDs: Set<String>
}

@MainActor
extension TodoRepository {
    /// Explicit one-shot fetches are authoritative refreshes; screen rendering
    /// remains cache-first through Firestore listeners and latency compensation.
    func fetchTodos(familyId: String) async throws -> [Todo] {
        let family = db.collection("family").document(familyId)
        async let cachedTodos = family.collection("todos").getDocuments()
        async let cachedSubscriptions = family.collection("guideSubscriptions").getDocuments()
        let todos = try await cachedTodos
        let subscriptions = try await cachedSubscriptions
        let projection = subscriptionProjection(from: subscriptions.documents)
        let result = projectedTodos(
            documents: todos.documents.map { ($0.documentID, $0.data()) },
            activeGenerationBySubscription: projection.activeGenerationBySubscription,
            inactiveSubscriptionIds: projection.inactiveSubscriptionIDs
        )
        CrashLogger.debugLog(
            "[TodoRepo] fetchTodos: \(result.count)/\(todos.documents.count) cached docs"
        )
        return result
    }

    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void
    ) -> ListenerHandle? {
        listenToTodos(familyId: familyId, onChange: onChange, onListenerEvent: { _ in })
    }

    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void,
        onListenerEvent: @MainActor @escaping (TodoListenerEvent) -> Void
    ) -> ListenerHandle? {
        let family = db.collection("family").document(familyId)
        let state = TodoGenerationListenerState(
            repository: self,
            onChange: onChange,
            onListenerEvent: onListenerEvent
        )
        return CompositeFirestoreListenerHandle(
            makeListenerHandles(for: family, state: state),
            onCancel: { Task { @MainActor in state.invalidate() } }
        )
    }

    private func makeListenerHandles(
        for family: DocumentReference,
        state: TodoGenerationListenerState
    ) -> [ListenerHandle] {
        [
            FirestoreListenerHandle(todoListener(for: family, state: state)),
            FirestoreListenerHandle(subscriptionListener(for: family, state: state))
        ]
    }

    private func todoListener(
        for family: DocumentReference,
        state: TodoGenerationListenerState
    ) -> ListenerRegistration {
        family.collection("todos").addSnapshotListener { snapshot, error in
            if let error {
                CrashLogger.log("[TodoRepo] listener error: \(error)")
                Task { @MainActor in state.updateTodosFailure(error.localizedDescription) }
                return
            }
            guard let snapshot else { return }
            let rows = snapshot.documents.map { ($0.documentID, $0.data()) }
            Task { @MainActor in state.updateTodos(rows) }
        }
    }

    private func subscriptionListener(
        for family: DocumentReference,
        state: TodoGenerationListenerState
    ) -> ListenerRegistration {
        family.collection("guideSubscriptions").addSnapshotListener { snapshot, error in
            if let error {
                CrashLogger.log("[TodoRepo] subscription listener error: \(error)")
                Task { @MainActor in state.updateSubscriptionsFailure(error.localizedDescription) }
                return
            }
            guard let snapshot else { return }
            let projection = self.subscriptionProjection(from: snapshot.documents)
            Task { @MainActor in
                state.updateSubscriptions(
                    projection.activeGenerationBySubscription,
                    inactiveSubscriptionIds: projection.inactiveSubscriptionIDs
                )
            }
        }
    }

    private func subscriptionProjection(
        from documents: [QueryDocumentSnapshot]
    ) -> TodoSubscriptionProjection {
        TodoSubscriptionProjection(
            activeGenerationBySubscription: Dictionary(
                uniqueKeysWithValues: documents.compactMap {
                    activeGeneration(from: $0)
                }
            ),
            inactiveSubscriptionIDs: Set(documents.compactMap {
                inactiveSubscriptionID(from: $0)
            })
        )
    }

    private func activeGeneration(
        from document: QueryDocumentSnapshot
    ) -> (String, ActiveGuideGeneration)? {
        let generation = document.data()["active_generation"] as? [String: Any]
        guard let operationID = generation?["operation_id"] as? String,
              let version = generation?["version"] as? Int else {
            return nil
        }
        return (document.documentID, ActiveGuideGeneration(operationId: operationID, version: version))
    }

    private func inactiveSubscriptionID(
        from document: QueryDocumentSnapshot
    ) -> String? {
        document.data()["active"] as? Bool == false ? document.documentID : nil
    }
}
