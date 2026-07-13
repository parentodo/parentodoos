import Foundation
import FirebaseAuth
@preconcurrency import FirebaseFirestore

@MainActor
final class TodoRepository: TodoRepositoryProtocol {
    let lifecycleAPI: (any TodoLifecycleAPIClient)?
    let serverMutationAPI: (any TodoServerMutationAPI)?

    init(
        lifecycleAPI: (any TodoLifecycleAPIClient)? = nil,
        serverMutationAPI: (any TodoServerMutationAPI)? = nil
    ) {
        self.lifecycleAPI = lifecycleAPI
        self.serverMutationAPI = serverMutationAPI ?? lifecycleAPI
    }

    lazy var db = Firestore.firestore(database: UserRepository.databaseName)
    var operationActorUIDProvider: @MainActor @Sendable () -> String? = {
        Auth.auth().currentUser?.uid
    }
    var operationActorMemberIDProvider:
        (@MainActor @Sendable (_ familyId: String, _ actorUID: String) async throws -> String)?
    var operationEnqueueOverride: (@MainActor @Sendable (TodoMutationOperation) throws -> Void)?
    var operationAcknowledgementOverride:
        (@MainActor @Sendable (TodoMutationOperation) async throws -> Void)?
    var operationDrainFamilies: Set<String> = []

    func validateActorMemberId(_ actorMemberId: String) throws {
        guard !actorMemberId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(
                domain: "TodoRepository",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey:
                    "Unable to save this Todo change because the active parent member is missing."]
            )
        }
    }
}

@MainActor
extension TodoRepository {
    /// Explicit one-shot fetches are authoritative refreshes; screen rendering
    /// remains cache-first through Firestore listeners and latency compensation.
    func fetchTodos(familyId: String) async throws -> [Todo] {
        let family = db.collection("family").document(familyId)
        async let cachedTodos = localFirstDocuments(in: family.collection("todos"))
        async let cachedSubscriptions = localFirstDocuments(in: family.collection("guideSubscriptions"))
        let todos = try await cachedTodos
        let subscriptions = try await cachedSubscriptions
        let operations = Dictionary(uniqueKeysWithValues: subscriptions.documents.compactMap { document -> (String, String)? in
            let value = document.data()["active_generation"]
            if let pointer = value as? [String: Any],
               let operation = pointer["operation_id"] as? String {
                return (document.documentID, operation)
            }
            return nil
        })
        let inactiveSubscriptions = Set(subscriptions.documents.compactMap { document in
            document.data()["active"] as? Bool == false ? document.documentID : nil
        })
        let rows = todos.documents.map { ($0.documentID, $0.data()) }
        let result = projectedTodos(
            documents: rows,
            activeOperationBySubscription: operations,
            inactiveSubscriptionIds: inactiveSubscriptions
        )
        CrashLogger.debugLog("[TodoRepo] fetchTodos: \(result.count)/\(todos.documents.count) cached docs")
        return result
    }

    func fetchActivityFeed(familyId: String, limit: Int = 50) async throws -> [TodoActivity] {
        try await fetchActivityFeed(
            familyId: familyId,
            startDate: .distantPast,
            endDate: .distantFuture,
            limit: limit
        )
    }

    func fetchActivityFeed(
        familyId: String,
        startDate: Date,
        endDate: Date,
        limit: Int = 50
    ) async throws -> [TodoActivity] {
        let query = db.collection("family").document(familyId)
            .collection("activities")
            .whereField("created_at", isGreaterThanOrEqualTo: Timestamp(date: startDate))
            .whereField("created_at", isLessThanOrEqualTo: Timestamp(date: endDate))
            .order(by: "created_at", descending: true)
            .limit(to: limit)
        let snapshot = try await query.getDocuments()
        return snapshot.documents.compactMap(activityFromDocument)
    }

    /// A status transition is server-authoritative. Its operation is persisted
    /// locally before a background drain attempts the existing endpoint.
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String
    ) async throws {
        try TodoUpdateMutationValidator.validateStatusToggle(
            familyId: familyId,
            todoId: todoId,
            currentStatus: currentStatus,
            actorMemberId: actorMemberId
        )
        guard let actorUID = operationActorUIDProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !actorUID.isEmpty else {
            throw TodoRepositoryMutationError.operationUnavailable
        }

        let todoRef = db.collection("family").document(familyId).collection("todos").document(todoId)
        let cached: DocumentSnapshot
        do {
            cached = try await todoRef.getDocument(source: .cache)
        } catch {
            cached = try await todoRef.getDocument()
        }
        guard let timestamp = cached.data()?["updated_at"] as? Timestamp else {
            throw TodoLifecycleAPIError.schema("Todo updated_at is unavailable in the local revision cache")
        }
        let expected = timestamp.dateValue()
        let target: TodoStatus = currentStatus == .pending ? .done : .pending
        let operation = TodoMutationOperation(
            familyId: familyId,
            todoId: todoId,
            payload: .statusTransition(
                TodoStatusTransitionPayload(
                    from: currentStatus,
                    to: target,
                    actorMemberId: actorMemberId,
                    expectedUpdatedAt: expected
                )
            ),
            expectedUpdatedAt: expected,
            actorUID: actorUID
        )
        try enqueue(operation)
        Task { @MainActor [weak self] in
            await self?.drainOperations(familyId: familyId)
        }
    }

    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await toggleTodoStatus(
            familyId: familyId,
            todoId: todoId,
            currentStatus: .done,
            actorMemberId: actorMemberId
        )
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
        let todoRegistration = family.collection("todos").addSnapshotListener { snapshot, error in
            if let error {
                CrashLogger.log("[TodoRepo] listener error: \(error)")
                Task { @MainActor in state.updateTodosFailure(error.localizedDescription) }
                return
            }
            guard let snapshot else { return }
            let rows = snapshot.documents.map { ($0.documentID, $0.data()) }
            Task { @MainActor in state.updateTodos(rows) }
        }
        let subscriptionRegistration = family.collection("guideSubscriptions").addSnapshotListener { snapshot, error in
            if let error {
                CrashLogger.log("[TodoRepo] subscription listener error: \(error)")
                Task { @MainActor in state.updateSubscriptionsFailure(error.localizedDescription) }
                return
            }
            guard let snapshot else { return }
            let operations = Dictionary(uniqueKeysWithValues: snapshot.documents.compactMap { document -> (String, String)? in
                let value = document.data()["active_generation"]
                if let pointer = value as? [String: Any],
                   let operation = pointer["operation_id"] as? String {
                    return (document.documentID, operation)
                }
                return nil
            })
            let inactiveSubscriptions = Set(snapshot.documents.compactMap { document in
                document.data()["active"] as? Bool == false ? document.documentID : nil
            })
            Task { @MainActor in
                state.updateSubscriptions(operations, inactiveSubscriptionIds: inactiveSubscriptions)
            }
        }
        return CompositeFirestoreListenerHandle(
            [FirestoreListenerHandle(todoRegistration), FirestoreListenerHandle(subscriptionRegistration)],
            onCancel: { Task { @MainActor in state.invalidate() } }
        )
    }

    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        let query = db.collection("family").document(familyId).collection("members")
        let snapshot = try await query.getDocuments()
        return snapshot.documents.compactMap { document in
            let data = document.data()
            guard let name = data["name"] as? String,
                  let role = data["role"] as? String,
                  let gender = data["gender"] as? String else { return nil }
            return FamilyMemberInfo(
                id: document.documentID,
                name: name,
                role: role,
                gender: gender,
                isBorn: data["is_born"] as? Bool ?? true,
                birthDate: (data["birth_date"] as? Timestamp)?.dateValue(),
                anchors: decodeMemberAnchors(data["anchors"]),
                archivedAt: (data["archived_at"] as? Timestamp)?.dateValue(),
                archivedBy: data["archived_by"] as? String,
                deletedAt: (data["deleted_at"] as? Timestamp)?.dateValue(),
                scheduledHardDeleteAt: (data["scheduled_hard_delete_at"] as? Timestamp)?.dateValue(),
                userId: data["user_id"] as? String
            )
        }
    }

    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig {
        let reference = db.collection("family").document(familyId)
        let document = try await reference.getDocument()
        guard let data = document.data(), let configData = data["briefing_config"] as? [String: Any] else {
            return .systemDefault
        }
        return decodeBriefingConfig(configData) ?? .systemDefault
    }

    /// Briefing configuration is an ordinary Firestore write; listener latency
    /// compensation surfaces it locally without a server-pending UI state.
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws {
        db.collection("family").document(familyId).updateData(
            [
                "briefing_config": encodeBriefingConfig(config),
                "updated_at": FieldValue.serverTimestamp()
            ],
            completion: nil
        )
    }

    nonisolated func encodeScheduleRule(_ rule: ScheduleRule) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(rule),
              let dictionary = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    nonisolated func decodeScheduleRule(_ value: Any?) -> ScheduleRule? {
        guard let dictionary = value as? [String: Any],
              JSONSerialization.isValidJSONObject(dictionary),
              let data = try? JSONSerialization.data(withJSONObject: dictionary) else {
            return nil
        }
        return try? JSONDecoder().decode(ScheduleRule.self, from: data)
    }

    private func localFirstDocuments(in collection: CollectionReference) async throws -> QuerySnapshot {
        try await collection.getDocuments()
    }

    private func encodeBriefingWindowConfig(_ window: BriefingWindowConfig) -> [String: Any] {
        var data: [String: Any] = ["hour": window.hour, "minute": window.minute, "enabled": window.enabled]
        if let weekday = window.weekday { data["weekday"] = weekday }
        return data
    }

    private func encodeBriefingConfig(_ config: BriefingConfig) -> [String: Any] {
        [
            "today": encodeBriefingWindowConfig(config.today),
            "this_week": encodeBriefingWindowConfig(config.thisWeek),
            "next_week": encodeBriefingWindowConfig(config.nextWeek)
        ]
    }

    private func decodeBriefingWindowConfig(_ data: [String: Any]) -> BriefingWindowConfig? {
        guard let hour = data["hour"] as? Int,
              let minute = data["minute"] as? Int,
              let enabled = data["enabled"] as? Bool else {
            return nil
        }
        return BriefingWindowConfig(hour: hour, minute: minute, weekday: data["weekday"] as? Int, enabled: enabled)
    }

    private func decodeBriefingConfig(_ data: [String: Any]) -> BriefingConfig? {
        guard let todayData = data["today"] as? [String: Any],
              let thisWeekData = data["this_week"] as? [String: Any],
              let nextWeekData = data["next_week"] as? [String: Any],
              let today = decodeBriefingWindowConfig(todayData),
              let thisWeek = decodeBriefingWindowConfig(thisWeekData),
              let nextWeek = decodeBriefingWindowConfig(nextWeekData) else {
            return nil
        }
        let withinAMonth: BriefingWindowConfig
        if let data = data["within_a_month"] as? [String: Any],
           let decoded = decodeBriefingWindowConfig(data) {
            withinAMonth = decoded
        } else {
            withinAMonth = BriefingConfig.systemDefault.withinAMonth
        }
        return BriefingConfig(today: today, thisWeek: thisWeek, nextWeek: nextWeek, withinAMonth: withinAMonth)
    }
}
