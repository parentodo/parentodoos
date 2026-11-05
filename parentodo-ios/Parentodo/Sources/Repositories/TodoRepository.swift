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
    var operationDrainRetryAttempts: [String: Int] = [:]
    var operationDrainRetries: [String: Task<Void, Never>] = [:]
    var operationDrainRetryWait: @MainActor @Sendable (Duration) async throws -> Void = { delay in
        try await Task.sleep(for: delay)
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
private struct TodoStatusToggleRequest {
    let familyID: String
    let todoID: String
    let currentStatus: TodoStatus
    let actorMemberID: String
    let occurredOn: String?

    init(
        familyID: String,
        todoID: String,
        currentStatus: TodoStatus,
        actorMemberID: String,
        occurredOn: String? = nil
    ) {
        self.familyID = familyID
        self.todoID = todoID
        self.currentStatus = currentStatus
        self.actorMemberID = actorMemberID
        self.occurredOn = occurredOn
    }

    var targetStatus: TodoStatus {
        currentStatus == .pending ? .done : .pending
    }

    func operation(
        expectedUpdatedAt: Date,
        actorUID: String
    ) -> TodoMutationOperation {
        TodoMutationOperation(
            familyId: familyID,
            todoId: todoID,
            payload: .statusTransition(
                TodoStatusTransitionPayload(
                    todoId: todoID,
                    from: currentStatus,
                    to: targetStatus,
                    actorMemberId: actorMemberID,
                    expectedUpdatedAt: expectedUpdatedAt,
                    occurredOn: occurredOn
                )
            ),
            expectedUpdatedAt: expectedUpdatedAt,
            actorUID: actorUID
        )
    }
}

@MainActor
extension TodoRepository {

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
        try await toggleTodoStatus(
            familyId: familyId,
            todoId: todoId,
            currentStatus: currentStatus,
            actorMemberId: actorMemberId,
            occurredOn: nil
        )
    }
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus,
        actorMemberId: String,
        occurredOn: String?
    ) async throws {
        try TodoUpdateMutationValidator.validateStatusToggle(
            familyId: familyId,
            todoId: todoId,
            currentStatus: currentStatus,
            actorMemberId: actorMemberId
        )
        let request = TodoStatusToggleRequest(
            familyID: familyId,
            todoID: todoId,
            currentStatus: currentStatus,
            actorMemberID: actorMemberId,
            occurredOn: occurredOn
        )
        let actorUID = try operationActorUID()
        let expectedUpdatedAt = try await cachedTodoUpdatedAt(for: request)
        try enqueue(request.operation(expectedUpdatedAt: expectedUpdatedAt, actorUID: actorUID))
        Task { @MainActor [weak self] in
            await self?.drainOperations(familyId: request.familyID)
        }
    }

    private func operationActorUID() throws -> String {
        guard let actorUID = operationActorUIDProvider()?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !actorUID.isEmpty else {
            throw TodoRepositoryMutationError.operationUnavailable
        }
        return actorUID
    }

    private func cachedTodoUpdatedAt(
        for request: TodoStatusToggleRequest
    ) async throws -> Date {
        let reference = db.collection("family").document(request.familyID)
            .collection("todos").document(request.todoID)
        let snapshot: DocumentSnapshot
        do {
            snapshot = try await reference.getDocument(source: .cache)
        } catch {
            snapshot = try await reference.getDocument()
        }
        guard let timestamp = snapshot.data()?["updated_at"] as? Timestamp else {
            throw TodoLifecycleAPIError.schema(
                "Todo updated_at is unavailable in the local revision cache"
            )
        }
        return TodoMutationTimestampRepository.revisionDate(timestamp)
    }

    func undoTodoStatus(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await toggleTodoStatus(
            familyId: familyId,
            todoId: todoId,
            currentStatus: .done,
            actorMemberId: actorMemberId,
            occurredOn: nil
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
