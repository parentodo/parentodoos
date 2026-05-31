import Foundation
import FirebaseFirestore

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
    func fetchGuides(familyId: String) async throws -> [GuideRecord]
    func toggleTodoStatus(familyId: String, todoId: String, currentStatus: TodoStatus) async throws
    func softDeleteTodo(familyId: String, todoId: String) async throws
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws
    func batchUpdateTodos(familyId: String, updates: [(todoId: String, fields: [String: Any])]) async throws
    func listenToTodos(familyId: String, onChange: @MainActor @escaping ([Todo]) -> Void) -> ListenerHandle?
    func fetchMembers(familyId: String) async throws -> [FamilyMemberInfo]
    func fetchBriefingConfig(familyId: String) async throws -> BriefingConfig
    func saveBriefingConfig(_ config: BriefingConfig, familyId: String) async throws
    func updateTaskTypes(familyId: String, updates: [(todoId: String, taskType: TaskType)]) async throws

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
        dueAt: Date?
    ) async throws
}

// MARK: - Implementation

@MainActor
final class TodoRepository: TodoRepositoryProtocol {
    lazy var db = Firestore.firestore(database: UserRepository.databaseName)

    /// Create a guide and all its resolved todos in a single atomic batch.
    func createFromGuide(
        familyId: String,
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) async throws {
        let familyRef = db.collection("family").document(familyId)
        let guideRef = familyRef.collection("guides").document()
        let subscriptionRef = familyRef.collection("guideSubscriptions").document()
        let batch = db.batch()
        let anchorRef = AnchorRef(memberId: memberId, kind: AnchorKind(anchorType: guide.anchorType))

        // 1. Create guide document
        batch.setData([
            "source_guide_id": guide.id,
            "anchor_type": guide.anchorType.rawValue,
            "assigned_member_ids": [memberId],
            "guide_version": 1,
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: guideRef)

        // 2. Create one subscription per Guide × Member pair. The legacy guide
        // document remains for existing UI, while this document is the precise
        // lifecycle boundary for unsubscribe/version approval.
        batch.setData([
            "guide_id": guide.id,
            "guide_document_id": guideRef.documentID,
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
        ], forDocument: subscriptionRef)

        // 3. Create individual todo documents
        for item in guide.items {
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            let todoRef = familyRef.collection("todos").document()

            var data: [String: Any] = [
                "guide_id": guideRef.documentID,
                "source_guide_id": guide.id,
                "source_guide_item_id": item.id,
                "subscription_id": subscriptionRef.documentID,
                "guide_version": 1,
                "title": item.title,
                "subject_kind": SubjectKind.member.rawValue,
                "subject_member_id": memberId,
                "anchor_ref": encodeAnchorRef(anchorRef),
                "anchor_offset": NSNull(),
                "sort_order": item.sortOrder,
                "window_start": window.windowStart,
                "window_end": window.windowEnd,
                "precision": window.precision.rawValue,
                "status": TodoStatus.pending.rawValue,
                "memo": NSNull(),
                "completed_at": NSNull(),
                "shift_intent": encodeShiftIntent(.none),
                "archived_at": NSNull(),
                "archived_by": NSNull(),
                "deleted_at": NSNull(),
                "pending_purge_at": NSNull(),
                "task_type": item.taskType?.rawValue as Any? ?? NSNull(),
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ]

            // Encode schedule_rule as nested map
            if let ruleData = encodeScheduleRule(item.scheduleRule) {
                data["schedule_rule"] = ruleData
            }

            // due_at: only for exact-day precision
            if let dueAt = window.dueAt {
                data["due_at"] = Timestamp(date: dueAt)
            } else {
                data["due_at"] = NSNull()
            }

            batch.setData(data, forDocument: todoRef)
        }

        try await batch.commit()
    }

    /// Create custom todos atomically via batch write.
    /// One todo per member. sortOrder = Int.max; reassignSortOrder corrects on next shift.
    func createCustomTodos(
        familyId: String,
        title: String,
        memberIds: [String],
        subjectKind requestedSubjectKind: SubjectKind = .member,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?
    ) async throws {
        let familyRef = db.collection("family").document(familyId)
        let batch = db.batch()

        // Empty memberIds → single family/undetermined todo depending on the
        // explicit subject selector. Member subjects still create one Todo per
        // selected member.
        let subjectKind = memberIds.isEmpty
            ? (requestedSubjectKind == .member ? .family : requestedSubjectKind)
            : SubjectKind.member
        let effectiveIds: [String?] = subjectKind == .member ? memberIds.map(Optional.some) : [nil]

        for memberId in effectiveIds {
            let todoRef = familyRef.collection("todos").document()
            let (startDate, endDate) = try parsePinnedWindow(start: windowStart, end: windowEnd)
            let shiftIntent: ShiftIntent = .pinned(
                windowStart: startDate,
                windowEnd: endDate,
                precision: precision
            )
            var data: [String: Any] = [
                "title": title,
                "subject_kind": subjectKind.rawValue,
                "subject_member_id": memberId ?? NSNull() as Any,
                "guide_id": guideId.map { $0 as Any } ?? NSNull(),
                "source_guide_id": NSNull(),
                "source_guide_item_id": NSNull(),
                "subscription_id": NSNull(),
                "guide_version": NSNull(),
                "anchor_ref": NSNull(),
                "anchor_offset": NSNull(),
                "schedule_rule": NSNull(),
                "shift_intent": encodeShiftIntent(shiftIntent),
                "sort_order": Int.max,
                "window_start": windowStart,
                "window_end": windowEnd,
                "precision": precision.rawValue,
                "status": TodoStatus.pending.rawValue,
                "memo": NSNull(),
                "completed_at": NSNull(),
                "archived_at": NSNull(),
                "archived_by": NSNull(),
                "deleted_at": NSNull(),
                "pending_purge_at": NSNull(),
                "task_type": NSNull(),
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ]

            if let dueAt {
                data["due_at"] = Timestamp(date: dueAt)
            } else {
                data["due_at"] = NSNull()
            }

            batch.setData(data, forDocument: todoRef)
        }

        try await batch.commit()
    }

    private func parsePinnedWindow(start: String, end: String) throws -> (Date, Date) {
        guard let startDate = Date.fromISODateString(start),
              let endDate = Date.fromISODateString(end) else {
            throw NSError(
                domain: "TodoRepository",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid custom Todo schedule window."]
            )
        }
        return (startDate, endDate)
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

    func fetchGuides(familyId: String) async throws -> [GuideRecord] {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("guides")
            .getDocuments()

        return snapshot.documents.compactMap { doc in
            let data = doc.data()
            guard let sourceGuideId = data["source_guide_id"] as? String,
                  let anchorTypeRaw = data["anchor_type"] as? String,
                  let anchorType = AnchorType(rawValue: anchorTypeRaw) else { return nil }
            let memberValues = data["assigned_member_ids"] as? [String] ?? []
            return GuideRecord(
                id: doc.documentID,
                sourceGuideId: sourceGuideId,
                anchorType: anchorType,
                assignedMemberIds: memberValues,
                guideVersion: data["guide_version"] as? Int ?? 1,
                createdAt: (data["created_at"] as? Timestamp)?.dateValue(),
                updatedAt: (data["updated_at"] as? Timestamp)?.dateValue(),
                unsubscribedAt: (data["unsubscribed_at"] as? Timestamp)?.dateValue(),
                pendingUpgradeTo: data["pending_upgrade_to"] as? Int
            )
        }
    }

    /// Toggle a todo between pending and done.
    func toggleTodoStatus(
        familyId: String,
        todoId: String,
        currentStatus: TodoStatus
    ) async throws {
        let ref = db.collection("family").document(familyId)
            .collection("todos").document(todoId)

        let newStatus: TodoStatus = currentStatus.isActive ? .done : .pending
        var updates: [String: Any] = [
            "status": newStatus.rawValue,
            "updated_at": FieldValue.serverTimestamp()
        ]

        if newStatus == .done {
            updates["completed_at"] = FieldValue.serverTimestamp()
        } else {
            updates["completed_at"] = NSNull()
        }

        try await ref.updateData(updates)
    }

    /// Soft-delete a todo by archiving it. The deleted state is reserved for
    /// purge-confirmed documents waiting for hard deletion.
    func softDeleteTodo(familyId: String, todoId: String) async throws {
        let ref = db.collection("family").document(familyId)
            .collection("todos").document(todoId)
        try await ref.updateData([
            "status": TodoStatus.archived.rawValue,
            "archived_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
    }

    /// Batch update multiple todos atomically.
    func batchUpdateTodos(familyId: String, updates: [(todoId: String, fields: [String: Any])]) async throws {
        let batch = db.batch()
        for update in updates {
            let ref = db.collection("family").document(familyId)
                .collection("todos").document(update.todoId)
            var fields = update.fields
            fields["updated_at"] = FieldValue.serverTimestamp()
            batch.updateData(fields, forDocument: ref)
        }
        try await batch.commit()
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
    func updateTaskTypes(familyId: String, updates: [(todoId: String, taskType: TaskType)]) async throws {
        guard !updates.isEmpty else { return }
        let batch = db.batch()
        for update in updates {
            let ref = db.collection("family").document(familyId)
                .collection("todos").document(update.todoId)
            batch.updateData([
                "task_type": update.taskType.rawValue,
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: ref)
        }
        try await batch.commit()
    }

    func encodeScheduleRule(_ rule: ScheduleRule) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(rule),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return dict
    }

    func decodeScheduleRule(_ value: Any?) -> ScheduleRule? {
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
}
