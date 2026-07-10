import Foundation
@preconcurrency import FirebaseFirestore

// MARK: - Protocol

@MainActor
protocol TodoRepositoryProtocol: Sendable {
    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) async throws

    func fetchTodos(familyId: String) async throws -> [Todo]
    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo]
    func fetchActivityFeed(
        familyId: String,
        startDate: Date,
        endDate: Date,
        limit: Int
    ) async throws -> [TodoActivity]
    func fetchGuides(familyId: String) async throws -> [GuideRecord]
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String
    ) async throws
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws
    func batchUpdateTodos(
        familyId: String,
        updates: [(todoId: String, fields: [String: Any])],
        actorMemberId: String
    ) async throws
    func shiftTodosWithChainTransaction(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        today: String,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [Todo]
    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle?
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo]
    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws
    func updateTaskTypes(
        familyId: String,
        updates: [(todoId: String, taskType: TaskType)],
        actorMemberId: String
    ) async throws

    // swiftlint:disable:next function_parameter_count
    func createCustomTodos(
        familyId: String,
        title: String,
        memberIds: [String],
        subjectKind: SubjectKind,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?,
        actorMemberId: String
    ) async throws
    func enqueue(_ operation: TodoMutationOperation) throws
    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation?
    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult
    func clearPendingMutations(familyId: String) throws
}

protocol TodoServerMutationAPI: Sendable {
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult
}

enum TodoRepositoryMutationError: Error {
    case storeUnavailable
}

extension TodoRepositoryProtocol {
    func enqueue(_ operation: TodoMutationOperation) throws {
        throw TodoRepositoryMutationError.storeUnavailable
    }

    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        throw TodoRepositoryMutationError.storeUnavailable
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        throw TodoRepositoryMutationError.storeUnavailable
    }

    func clearPendingMutations(familyId: String) throws {
        throw TodoRepositoryMutationError.storeUnavailable
    }
}

// MARK: - Implementation

@MainActor
// swiftlint:disable:next type_body_length
final class TodoRepository: TodoRepositoryProtocol {
    private let mutationStore: (any TodoMutationStore)?
    private let serverMutationAPI: (any TodoServerMutationAPI)?

    init(mutationStore: (any TodoMutationStore)? = nil,
         serverMutationAPI: (any TodoServerMutationAPI)? = nil) {
        self.mutationStore = mutationStore
        self.serverMutationAPI = serverMutationAPI
    }

    func enqueue(_ operation: TodoMutationOperation) throws {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        try mutationStore.append(operation)
    }

    func nextQueuedMutation(familyId: String, todoId: String) throws -> TodoMutationOperation? {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        return try mutationStore.nextHead(familyId: familyId, todoId: todoId)
    }

    func replay(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        guard let mutationStore, let serverMutationAPI else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        try mutationStore.markInFlight(id: operation.id)
        do {
            let result = try await serverMutationAPI.apply(operation)
            try mutationStore.acknowledge(id: operation.id, result: result)
            return result
        } catch {
            try mutationStore.retry(id: operation.id, error: String(describing: error))
            throw error
        }
    }

    func clearPendingMutations(familyId: String) throws {
        guard let mutationStore else { throw TodoRepositoryMutationError.storeUnavailable }
        try mutationStore.removeFamily(familyId: familyId)
    }
    lazy var db = Firestore.firestore(database: UserRepository.databaseName)
    var chainShiftFailureInjection: TodoRepositoryChainShiftFailureInjection?
    var guideCreationTodayProvider: @Sendable () -> Date = { Date() }
    var guideCreationCalendar = Calendar(identifier: .gregorian)
    private(set) var mutationPersistenceStartedForTesting = false

    func markMutationPersistenceStartedForTesting() {
        mutationPersistenceStartedForTesting = true
    }

    /// Create a guide and all its resolved todos in a single atomic batch.
    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) async throws {
        try TodoCreateMutationValidator.validateGuideCreate(
            familyId: familyId,
            guide: guide,
            memberId: memberId
        )
        let familyRef = db.collection("family").document(familyId)
        let subscriptionRef = familyRef.collection("guideSubscriptions")
            .document("\(guide.id)__\(memberId)")
        let subscriptionExists = try await subscriptionRef.getDocument().exists
        let existingSourceItemIds = try await existingGuideTodoSourceItemIds(
            familyRef: familyRef,
            subscriptionId: subscriptionRef.documentID
        )
        let batch = db.batch()
        let anchorRef = AnchorRef(memberId: memberId, kind: AnchorKind(anchorType: guide.anchorType))

        // 1. Create or reactivate one subscription per Guide × Member pair.
        // The deterministic document id is the lifecycle boundary for
        // unsubscribe/version approval and resubscribe gap-fill.
        if subscriptionExists {
            batch.updateData(
                guideSubscriptionResubscribeData(guideId: guide.id, memberId: memberId, anchorRef: anchorRef),
                forDocument: subscriptionRef
            )
        } else {
            batch.setData(
                guideSubscriptionData(guideId: guide.id, memberId: memberId, anchorRef: anchorRef),
                forDocument: subscriptionRef
            )
        }

        let resolvedItems = GuideTodoCreationFilter.itemsToCreate(
            guide: guide,
            anchorDate: anchorDate,
            today: guideCreationTodayProvider(),
            calendar: guideCreationCalendar
        )

        // 3. Create only missing Todo documents. This keeps deterministic
        // resubscribe idempotent and gap-fills guide items added while a
        // subscription was inactive.
        for resolvedItem in resolvedItems where !existingSourceItemIds.contains(resolvedItem.item.id) {
            try appendGuideTodoCreation(
                resolvedItem: resolvedItem,
                familyRef: familyRef,
                subscriptionId: subscriptionRef.documentID,
                batch: batch,
                guide: guide,
                memberId: memberId,
                anchorRef: anchorRef
            )
        }

        mutationPersistenceStartedForTesting = true
        try await batch.commit()
    }

    private func guideSubscriptionData(
        guideId: String,
        memberId: String,
        anchorRef: AnchorRef
    ) -> [String: Any] {
        [
            "guide_id": guideId,
            "guide_document_id": guideId,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId,
            "anchor_ref": encodeAnchorRef(anchorRef),
            "guide_version": 1,
            "started_at": FieldValue.serverTimestamp(),
            "unsubscribed_at": NSNull(),
            "pending_upgrade_to": NSNull(),
            "approved_at": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ]
    }

    private func guideSubscriptionResubscribeData(
        guideId: String,
        memberId: String,
        anchorRef: AnchorRef
    ) -> [String: Any] {
        [
            "guide_id": guideId,
            "guide_document_id": guideId,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId,
            "anchor_ref": encodeAnchorRef(anchorRef),
            "guide_version": 1,
            "unsubscribed_at": NSNull(),
            "pending_upgrade_to": NSNull(),
            "approved_at": NSNull(),
            "updated_at": FieldValue.serverTimestamp()
        ]
    }

    private func existingGuideTodoSourceItemIds(
        familyRef: DocumentReference,
        subscriptionId: String
    ) async throws -> Set<String> {
        let snapshot = try await familyRef.collection("todos")
            .whereField("subscription_id", isEqualTo: subscriptionId)
            .getDocuments(source: .server)
        return Set(snapshot.documents.compactMap { $0.data()["source_guide_item_id"] as? String })
    }

    // swiftlint:disable:next function_parameter_count
    func validateGuideTodoCreate(
        todoId: String,
        item: GuideItem,
        memberId: String,
        guideId: String,
        subscriptionId: String,
        anchorRef: AnchorRef
    ) throws {
        try TodoCreateMutationValidator.validateTodoDocumentCreate(
            todoId: todoId,
            title: item.title,
            subjectKind: .member,
            subjectMemberId: memberId,
            guideId: guideId,
            subscriptionId: subscriptionId,
            anchorRef: anchorRef,
            anchorOffset: nil,
            scheduleRule: item.scheduleRule,
            shiftIntent: .none,
            status: .pending
        )
    }

    /// Fetch all todos for a family, ordered by window_start.
    func fetchTodos(familyId: String) async throws -> [Todo] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("todos")
            .order(by: "window_start")
            .getDocuments(source: .server)

        let result = snapshot.documents.compactMap { doc in
            todoFromDocument(doc)
        }
        CrashLogger.debugLog("[TodoRepo] fetchTodos: \(result.count)/\(snapshot.documents.count) docs")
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

    /// Toggle a todo between pending and done.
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
        mutationPersistenceStartedForTesting = true

        let ref = db.collection("family").document(familyId)
            .collection("todos").document(todoId)

        let newStatus: TodoStatus = currentStatus == .pending ? .done : .pending
        let updates = Self.statusToggleFieldsForTransaction(
            currentStatus: currentStatus,
            actorMemberId: actorMemberId
        )
        let activitiesCollection = db.collection("family").document(familyId)
            .collection("activities")

        nonisolated(unsafe) let transactionBlock = Self.makeStatusToggleTransactionBlock(
            ref: ref,
            todoId: todoId,
            updates: updates,
            newStatus: newStatus,
            actorMemberId: actorMemberId,
            activitiesCollection: activitiesCollection
        )
        _ = try await db.runTransaction(transactionBlock)
    }

    /// Batch update multiple todos atomically.
    func batchUpdateTodos(
        familyId: String,
        updates: [(todoId: String, fields: [String: Any])],
        actorMemberId: String
    ) async throws {
        try TodoUpdateMutationValidator.validateBatchUpdate(
            familyId: familyId,
            updates: updates,
            actorMemberId: actorMemberId
        )
        guard !updates.isEmpty else { return }
        mutationPersistenceStartedForTesting = true

        let familyRef = db.collection("family").document(familyId)
        let todosCollection = familyRef.collection("todos")
        let activitiesCollection = familyRef.collection("activities")
        nonisolated(unsafe) let transactionBlock = Self.makeBatchUpdateTransactionBlock(
            updates: updates,
            todosCollection: todosCollection,
            actorMemberId: actorMemberId,
            activitiesCollection: activitiesCollection
        )
        _ = try await db.runTransaction(transactionBlock)
    }

    /// Listen to all todos for a family in real-time via snapshot listener.
    /// Returns a `ListenerHandle` the caller MUST retain and cancel — otherwise the
    /// underlying Firestore gRPC channel stays alive and the process won't exit
    /// cleanly (manifested historically as a 300s xcodebuild timeout after all
    /// tests pass). `FamilyDataStore.deinit` is the canonical cleanup site.
    func listenToTodos(
        familyId: String,
        onChange: @MainActor @escaping ([Todo]) -> Void
    ) -> ListenerHandle? {
        let registration = db.collection("family").document(familyId)
            .collection("todos")
            .order(by: "window_start")
            .addSnapshotListener { [weak self] snapshot, error in
                if let error {
                    CrashLogger.log("[TodoRepo] listener error: \(error)")
                    return
                }
                guard let self, let snapshot else {
                    CrashLogger.log("[TodoRepo] listener: self or snapshot nil")
                    return
                }
                let todos = snapshot.documents.compactMap { doc in
                    self.todoFromDocument(doc)
                }
                let src = snapshot.metadata.isFromCache ? "cache" : "server"
                CrashLogger.log("[TodoRepo] listener: \(todos.count)/\(snapshot.documents.count) [\(src)]")
                Task { @MainActor in
                    onChange(todos)
                }
            }
        return FirestoreListenerHandle(registration)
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

    /// Batch update task_type for multiple todos (used by TaskTypeMigration).
    func updateTaskTypes(
        familyId: String,
        updates: [(todoId: String, taskType: TaskType)],
        actorMemberId: String
    ) async throws {
        try TodoUpdateMutationValidator.validateTaskTypeUpdate(
            familyId: familyId,
            updates: updates,
            actorMemberId: actorMemberId
        )
        guard !updates.isEmpty else { return }
        mutationPersistenceStartedForTesting = true
        let batch = db.batch()
        for update in updates {
            let ref = db.collection("family").document(familyId)
                .collection("todos").document(update.todoId)
            batch.updateData([
                "task_type": update.taskType.rawValue,
                "updated_at": FieldValue.serverTimestamp(),
                "updated_by": actorMemberId
            ], forDocument: ref)
        }
        try await batch.commit()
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
