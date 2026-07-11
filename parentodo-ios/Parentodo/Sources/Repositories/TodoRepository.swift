import Foundation
@preconcurrency import FirebaseFirestore

// MARK: - Implementation

@MainActor
final class TodoRepository: TodoRepositoryProtocol {
    let lifecycleAPI: (any TodoLifecycleAPIClient)?
    let mutationStore: (any TodoMutationStore)?
    let serverMutationAPI: (any TodoServerMutationAPI)?

    init(mutationStore: (any TodoMutationStore)? = nil,
         serverMutationAPI: (any TodoServerMutationAPI)? = nil,
         lifecycleAPI: (any TodoLifecycleAPIClient)? = nil) {
        self.mutationStore = mutationStore
        self.serverMutationAPI = serverMutationAPI
        self.lifecycleAPI = lifecycleAPI
    }

    lazy var db = Firestore.firestore(database: UserRepository.databaseName)
    var guideCreationTodayProvider: @Sendable () -> Date = { Date() }
    var mutationRetryClock: @Sendable () -> Date = { Date() }
    var mutationRetrySleeper: @Sendable (UInt64) async -> Void = { nanoseconds in
        try? await Task.sleep(nanoseconds: nanoseconds)
    }
    var guideCreationCalendar = Calendar(identifier: .gregorian)
    struct MutationDrainState {
        var running = false
        var wakeRequested = false
        var retryTask: Task<Void, Never>?
        var retryAt: Date?
    }
    var mutationDrainStates: [String: MutationDrainState] = [:]
    func scheduleMutationDrain(familyId: String) {
        Task { @MainActor [weak self] in
            await self?.drainMutations(familyId: familyId)
        }
    }

    func scheduleMutationRetry(familyId: String, retryAt: Date) {
        var state = mutationDrainStates[familyId] ?? MutationDrainState()
        if let scheduled = state.retryAt, scheduled <= retryAt {
            return
        }
        state.retryTask?.cancel()
        state.retryAt = retryAt
        let delay = max(0, retryAt.timeIntervalSince(mutationRetryClock()))
        state.retryTask = Task { @MainActor [weak self] in
            let nanoseconds = UInt64(min(delay, 86_400) * 1_000_000_000)
            await self?.mutationRetrySleeper(nanoseconds)
            guard !Task.isCancelled else { return }
            await self?.drainMutations(familyId: familyId)
        }
        mutationDrainStates[familyId] = state
    }
    var mutationConflictRefetch: (@MainActor @Sendable (String) async throws -> Void)?

}
@MainActor
extension TodoRepository {

    /// Creates or reactivates a Guide subscription and its missing Todos atomically.
    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date,
        actorMemberId: String
    ) async throws {
        try TodoCreateMutationValidator.validateGuideCreate(
            familyId: familyId,
            guide: guide,
            memberId: memberId
        )
        try validateActorMemberId(actorMemberId)

        let familyRef = db.collection("family").document(familyId)
        let subscriptionId = "\(guide.id)__\(memberId)"
        let subscriptionRef = familyRef.collection("guideSubscriptions").document(subscriptionId)
        let todoRefs = guide.items.map {
            familyRef.collection("todos").document("\(subscriptionId)__\($0.id)")
        }
        let activityRef = familyRef.collection("activities").document("\(subscriptionId)__subscribed")
        let anchorRef: [String: Any] = [
            "owner_member_id": memberId,
            "kind": AnchorKind(anchorType: guide.anchorType).rawValue
        ]
        let payloads = try guideTodoPayloads(
            guide: guide,
            memberId: memberId,
            actorMemberId: actorMemberId,
            anchorDate: anchorDate,
            subscriptionId: subscriptionId,
            anchorRef: anchorRef
        )
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            db.runTransaction(
                Self.makeGuideCreationTransactionBlock(
                    subscriptionRef: subscriptionRef,
                    todoRefs: todoRefs,
                    activityRef: activityRef,
                    guide: guide,
                    memberId: memberId,
                    anchorRef: anchorRef,
                    payloads: payloads,
                    actorMemberId: actorMemberId
                ),
                completion: { _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            )
        }
    }
    /// Fetch all todos for a family, resolving Guide generations after reading
    /// the subscription pointer. Sorting occurs after projection.
    func fetchTodos(familyId: String) async throws -> [Todo] {
        let family = db.collection("family").document(familyId)
        let todos = try await family.collection("todos").getDocuments(source: .server)
        let subscriptions = try await family.collection("guideSubscriptions").getDocuments(source: .server)
        let operations = Dictionary(uniqueKeysWithValues: subscriptions.documents.compactMap { doc -> (String, String)? in
            let value = doc.data()["active_generation"]
            if let pointer = value as? [String: Any],
               let operation = pointer["operation_id"] as? String { return (doc.documentID, operation) }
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
        CrashLogger.debugLog("[TodoRepo] fetchTodos: \(result.count)/\(todos.documents.count) docs")
        return result
    }

    /// Fetch append-only activity feed entries newest first.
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
        let snapshot = try await db.collection("family").document(familyId)
            .collection("activities")
            .whereField("created_at", isGreaterThanOrEqualTo: Timestamp(date: startDate))
            .whereField("created_at", isLessThanOrEqualTo: Timestamp(date: endDate))
            .order(by: "created_at", descending: true)
            .limit(to: limit)
            .getDocuments(source: .server)

        return snapshot.documents.compactMap(activityFromDocument)
    }

    /// Toggle a todo between pending and done through the callable API. The
    /// durable operation is appended before any optimistic success is exposed.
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
        guard let mutationStore else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        let expected: Date
        if let unresolved = try mutationStore.latestUnresolvedStatus(
            familyId: familyId,
            todoId: todoId
        ) {
            expected = unresolved.expectedUpdatedAt
        } else {
            let cached = try await db.collection("family")
                .document(familyId)
                .collection("todos")
                .document(todoId)
                .getDocument(source: .cache)
            guard let timestamp = cached.data()?["updated_at"] as? Timestamp else {
                throw TodoLifecycleAPIError.schema(
                    "Todo updated_at is unavailable in the local revision cache"
                )
            }
            expected = timestamp.dateValue()
        }
        let target: TodoStatus = currentStatus == .pending ? .done : .pending
        let payload = TodoStatusTransitionPayload(
            from: currentStatus,
            to: target,
            actorMemberId: actorMemberId,
            expectedUpdatedAt: expected
        )
        _ = try mutationStore.appendAtomically(
            familyId: familyId,
            todoId: todoId,
            payload: .statusTransition(payload),
            expectedUpdatedAt: expected
        )
        scheduleMutationDrain(familyId: familyId)
    }


    /// Listen to all todos for a family in real-time via snapshot listener.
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
            let operations = Dictionary(uniqueKeysWithValues: snapshot.documents.compactMap { doc -> (String, String)? in
                let value = doc.data()["active_generation"]
                if let pointer = value as? [String: Any],
                   let operation = pointer["operation_id"] as? String { return (doc.documentID, operation) }
                return nil
            })
            let inactiveSubscriptions = Set(snapshot.documents.compactMap { document in
                document.data()["active"] as? Bool == false ? document.documentID : nil
            })
            Task { @MainActor in
                state.updateSubscriptions(
                    operations,
                    inactiveSubscriptionIds: inactiveSubscriptions
                )
            }
        }
        return CompositeFirestoreListenerHandle(
            [
                FirestoreListenerHandle(todoRegistration),
                FirestoreListenerHandle(subscriptionRegistration)
            ],
            onCancel: { Task { @MainActor in state.invalidate() } }
        )
    }

    /// Fetch all family members as FamilyMemberInfo (Foundation-only type).
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("members")
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            let data = doc.data()
            guard let name = data["name"] as? String,
                  let role = data["role"] as? String,
                  let gender = data["gender"] as? String else { return nil }
            let birthDate = (data["birth_date"] as? Timestamp)?.dateValue()
            return FamilyMemberInfo(
                id: doc.documentID,
                name: name,
                role: role,
                gender: gender,
                isBorn: data["is_born"] as? Bool ?? true,
                birthDate: birthDate,
                anchors: decodeMemberAnchors(data["anchors"]),
                archivedAt: (data["archived_at"] as? Timestamp)?.dateValue(),
                archivedBy: data["archived_by"] as? String,
                deletedAt: (data["deleted_at"] as? Timestamp)?.dateValue(),
                scheduledHardDeleteAt: (data["scheduled_hard_delete_at"] as? Timestamp)?.dateValue(),
                userId: data["user_id"] as? String
            )
        }
    }

    /// Fetch BriefingConfig from the family document. Returns systemDefault if not set.
    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig {
        let doc = try await db.collection("family").document(familyId).getDocument()
        guard let data = doc.data(),
              let configData = data["briefing_config"] as? [String: Any] else {
            return .systemDefault
        }
        return decodeBriefingConfig(configData) ?? .systemDefault
    }

    /// Save BriefingConfig to the family document.
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws {
        let encoded = encodeBriefingConfig(config)
        try await db.collection("family").document(familyId).updateData([
            "briefing_config": encoded,
            "updated_at": FieldValue.serverTimestamp()
        ])
    }


    nonisolated func encodeScheduleRule(_ rule: ScheduleRule) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(rule),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return dict
    }

    nonisolated func decodeScheduleRule(_ value: Any?) -> ScheduleRule? {
        guard let dict = value as? [String: Any],
              JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict)
        else { return nil }
        return try? JSONDecoder().decode(ScheduleRule.self, from: data)
    }

    private func encodeBriefingWindowConfig(_ w: BriefingWindowConfig) -> [String: Any] {
        var d: [String: Any] = ["hour": w.hour, "minute": w.minute, "enabled": w.enabled]
        if let weekday = w.weekday { d["weekday"] = weekday }
        return d
    }

    private func encodeBriefingConfig(_ config: BriefingConfig) -> [String: Any] {
        return [
            "today": encodeBriefingWindowConfig(config.today),
            "this_week": encodeBriefingWindowConfig(config.thisWeek),
            "next_week": encodeBriefingWindowConfig(config.nextWeek)
        ]
    }

    private func decodeBriefingWindowConfig(_ d: [String: Any]) -> BriefingWindowConfig? {
        guard let hour = d["hour"] as? Int,
              let minute = d["minute"] as? Int,
              let enabled = d["enabled"] as? Bool else { return nil }
        return BriefingWindowConfig(hour: hour, minute: minute, weekday: d["weekday"] as? Int, enabled: enabled)
    }

    private func decodeBriefingConfig(_ d: [String: Any]) -> BriefingConfig? {
        guard let todayMap = d["today"] as? [String: Any],
              let thisWeekMap = d["this_week"] as? [String: Any],
              let nextWeekMap = d["next_week"] as? [String: Any],
              let today = decodeBriefingWindowConfig(todayMap),
              let thisWeek = decodeBriefingWindowConfig(thisWeekMap),
              let nextWeek = decodeBriefingWindowConfig(nextWeekMap) else { return nil }
        // withinAMonth is optional — fall back to system default if missing from Firestore
        let withinAMonth: BriefingWindowConfig
        if let withinAMonthMap = d["within_a_month"] as? [String: Any],
           let decoded = decodeBriefingWindowConfig(withinAMonthMap) {
            withinAMonth = decoded
        } else {
            withinAMonth = BriefingConfig.systemDefault.withinAMonth
        }
        return BriefingConfig(today: today, thisWeek: thisWeek, nextWeek: nextWeek, withinAMonth: withinAMonth)
    }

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
