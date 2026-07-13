import Foundation
import FirebaseFirestore

// MARK: - Guide subscription records

private typealias GuideSubscriptionRecord = (guideRecordId: String, subscription: GuideSubscription)

private enum GuideProjectionError: Error {
    case malformedSubscription(documentId: String, field: String)
    case inconsistentGuideGroup(documentId: String)
}

extension TodoRepository {
    func fetchGuides(familyId: String) async throws -> [GuideRecord] {
        let query = db.collection("family").document(familyId).collection("guideSubscriptions")
        let snapshot = try await query.getDocuments()

        let rows = try snapshot.documents.map { document in
            try guideSubscriptionRecordFromDocument(id: document.documentID, data: document.data())
        }

        return try Dictionary(grouping: rows, by: { $0.guideRecordId })
            .values
            .map { rows in
                try guideRecordFromSubscriptions(
                    guideDocumentId: rows[0].guideRecordId,
                    subscriptions: rows.map(\.subscription)
                )
            }
            .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
    }

    private func guideSubscriptionRecordFromDocument(
        id: String,
        data: [String: Any]
    ) throws -> GuideSubscriptionRecord {
        let subscription = try guideSubscriptionFromDocument(id: id, data: data)
        guard let guideRecordId = data["guide_document_id"] as? String, !guideRecordId.isEmpty else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "guide_document_id")
        }
        return (guideRecordId, subscription)
    }

    private func guideSubscriptionFromDocument(id: String, data: [String: Any]) throws -> GuideSubscription {
        let identity = try guideSubscriptionIdentity(id: id, data: data)
        let anchorRef = try guideSubscriptionAnchor(id: id, data: data, subjectKind: identity.subjectKind)
        return GuideSubscription(
            id: id,
            guideId: identity.guideId,
            subjectKind: identity.subjectKind,
            subjectMemberId: data["subject_member_id"] as? String,
            anchorRef: anchorRef,
            guideVersion: identity.guideVersion,
            startedAt: try requiredStartedAt(id: id, data: data),
            revisionDate: try optionalDate("updated_at", id: id, data: data),
            unsubscribedAt: try optionalDate("unsubscribed_at", id: id, data: data),
            pendingUpgradeTo: try optionalInt("pending_upgrade_to", id: id, data: data),
            approvedAt: try optionalDate("approved_at", id: id, data: data)
        )
    }

    private func guideSubscriptionIdentity(
        id: String,
        data: [String: Any]
    ) throws -> (guideId: String, subjectKind: SubjectKind, guideVersion: Int) {
        guard !id.isEmpty else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "document_id")
        }
        guard let guideId = data["guide_id"] as? String, !guideId.isEmpty else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "guide_id")
        }
        guard let rawKind = data["subject_kind"] as? String,
              let subjectKind = SubjectKind(rawValue: rawKind) else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "subject_kind")
        }
        guard let guideVersion = data["guide_version"] as? Int, guideVersion > 0 else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "guide_version")
        }
        return (guideId, subjectKind, guideVersion)
    }

    private func guideSubscriptionAnchor(
        id: String,
        data: [String: Any],
        subjectKind: SubjectKind
    ) throws -> AnchorRef {
        guard let value = data["anchor_ref"], let anchorRef = decodeAnchorRef(value) else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "anchor_ref")
        }
        if subjectKind == .member {
            guard let memberId = data["subject_member_id"] as? String,
                  !memberId.isEmpty,
                  memberId == anchorRef.ownerMemberId else {
                throw GuideProjectionError.malformedSubscription(documentId: id, field: "subject_member_id")
            }
        }
        return anchorRef
    }

    private func requiredStartedAt(id: String, data: [String: Any]) throws -> Date {
        guard let timestamp = data["subscribed_at"] as? Timestamp else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: "subscribed_at")
        }
        return timestamp.dateValue()
    }

    private func optionalDate(_ field: String, id: String, data: [String: Any]) throws -> Date? {
        guard let value = data[field], !(value is NSNull) else { return nil }
        guard let timestamp = value as? Timestamp else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: field)
        }
        return timestamp.dateValue()
    }

    private func optionalInt(_ field: String, id: String, data: [String: Any]) throws -> Int? {
        guard let value = data[field], !(value is NSNull) else { return nil }
        guard let integer = value as? Int else {
            throw GuideProjectionError.malformedSubscription(documentId: id, field: field)
        }
        return integer
    }

    private func guideRecordFromSubscriptions(
        guideDocumentId: String,
        subscriptions: [GuideSubscription]
    ) throws -> GuideRecord {
        guard !guideDocumentId.isEmpty, let first = subscriptions.first,
              subscriptions.allSatisfy({ $0.guideId == first.guideId }),
              subscriptions.allSatisfy({ $0.anchorRef?.kind == first.anchorRef?.kind }),
              let anchorKind = first.anchorRef?.kind else {
            throw GuideProjectionError.inconsistentGuideGroup(documentId: guideDocumentId)
        }
        let unsubscribedAt = subscriptions.allSatisfy { $0.unsubscribedAt != nil }
            ? subscriptions.compactMap(\.unsubscribedAt).max()
            : nil
        let updatedAt = subscriptions.compactMap(\.revisionDate).max()
        let pendingUpgradeTargets = Set(subscriptions.compactMap(\.pendingUpgradeTo))
        guard pendingUpgradeTargets.count <= 1 else {
            throw GuideProjectionError.inconsistentGuideGroup(documentId: guideDocumentId)
        }
        return GuideRecord(
            id: guideDocumentId,
            sourceGuideId: first.guideId,
            anchorType: AnchorType(anchorKind: anchorKind),
            guideVersion: subscriptions.map(\.guideVersion).max() ?? first.guideVersion,
            createdAt: subscriptions.map(\.startedAt).min(),
            updatedAt: updatedAt,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: pendingUpgradeTargets.first,
            subscriptions: subscriptions
        )
    }
}

enum GuideCreationError: Error {
    case invalidScheduleRule
}

extension TodoRepository {
    func guideCreatePayload(
        guide: Guide,
        memberId: String,
        anchorDate: Date
    ) throws -> TodoGuideCreatePayload {
        let subscriptionId = "\(guide.id)__\(memberId)"
        let anchorRef = AnchorRef(ownerMemberId: memberId, kind: AnchorKind(anchorType: guide.anchorType))
        let todoCreates = try guide.items.map { item in
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            let snapshot = TodoGuideTodoCreate(
                id: "\(subscriptionId)__\(item.id)",
                title: item.title,
                guideId: guide.id,
                sourceGuideId: guide.id,
                sourceGuideItemId: item.id,
                subscriptionId: subscriptionId,
                guideVersion: 1,
                subjectMemberId: memberId,
                anchorRef: anchorRef,
                scheduleRule: item.scheduleRule,
                sortOrder: item.sortOrder,
                windowStart: window.windowStart,
                windowEnd: window.windowEnd,
                precision: window.precision,
                taskType: item.taskType
            )
            guard snapshot.isValid else { throw GuideCreationError.invalidScheduleRule }
            return snapshot
        }
        return TodoGuideCreatePayload(
            guideId: guide.id,
            guideVersion: 1,
            subjectMemberId: memberId,
            anchorDate: anchorDate,
            anchorKind: anchorRef.kind,
            subscriptionId: subscriptionId,
            activityId: "\(subscriptionId)__subscribed",
            todoCreates: todoCreates
        )
    }

    nonisolated static func guideOperationPayloadData(_ payload: TodoGuideCreatePayload) -> [String: Any] {
        [
            "guide_id": payload.guideId,
            "guide_version": payload.guideVersion,
            "subject_member_id": payload.subjectMemberId,
            "anchor_date": Timestamp(date: payload.anchorDate),
            "anchor_kind": payload.anchorKind.rawValue,
            "subscription_id": payload.subscriptionId,
            "activity_id": payload.activityId,
            "todo_creates": payload.todoCreates.map(guideTodoOperationData)
        ]
    }

    nonisolated static func guideCreatePayload(fromOperationData data: [String: Any]) -> TodoGuideCreatePayload? {
        guard let guideId = data["guide_id"] as? String,
              let guideVersion = data["guide_version"] as? Int,
              let subjectMemberId = data["subject_member_id"] as? String,
              let anchorDate = (data["anchor_date"] as? Timestamp)?.dateValue(),
              let anchorKindRaw = data["anchor_kind"] as? String,
              let anchorKind = AnchorKind(rawValue: anchorKindRaw),
              let subscriptionId = data["subscription_id"] as? String,
              let activityId = data["activity_id"] as? String,
              let todoData = data["todo_creates"] as? [[String: Any]] else {
            return nil
        }
        let todoCreates = todoData.compactMap(guideTodoOperationSnapshot)
        guard todoCreates.count == todoData.count else { return nil }
        let payload = TodoGuideCreatePayload(
            guideId: guideId,
            guideVersion: guideVersion,
            subjectMemberId: subjectMemberId,
            anchorDate: anchorDate,
            anchorKind: anchorKind,
            subscriptionId: subscriptionId,
            activityId: activityId,
            todoCreates: todoCreates
        )
        return payload.isValid ? payload : nil
    }

    nonisolated static func makeGuideOperationTransactionBlock(
        operationRef: DocumentReference,
        familyRef: DocumentReference
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer in
            do {
                let operationSnapshot = try transaction.getDocument(operationRef)
                guard let operation = operationFromDocument(
                    id: operationSnapshot.documentID,
                    familyId: familyRef.documentID,
                    data: operationSnapshot.data()
                ), operation.type == .guideCreate, operation.state == .queued,
                   let payload = operation.guideCreatePayload else {
                    return nil
                }

                let subscriptionRef = familyRef.collection("guideSubscriptions").document(payload.subscriptionId)
                let todoRefs = payload.todoCreates.map {
                    familyRef.collection("todos").document($0.id)
                }
                let activityRef = familyRef.collection("activities").document(payload.activityId)
                let subscription = try transaction.getDocument(subscriptionRef)
                let existingTodos = try todoRefs.map { try transaction.getDocument($0) }
                let activity = try transaction.getDocument(activityRef)

                if !subscription.exists {
                    transaction.setData(guideSubscriptionData(payload), forDocument: subscriptionRef)
                }
                writeMissingGuideTodos(
                    transaction: transaction,
                    references: todoRefs,
                    existing: existingTodos,
                    payloads: payload.todoCreates,
                    actorMemberId: operation.actorMemberId
                )
                if !activity.exists {
                    transaction.setData(
                        guideActivityData(
                            todoIDs: todoRefs.map(\.documentID),
                            actorMemberId: operation.actorMemberId
                        ),
                        forDocument: activityRef
                    )
                }
                transaction.updateData([
                    "state": TodoMutationState.acknowledged.rawValue,
                    "attempt_count": operation.attemptCount + 1,
                    "last_error_code": NSNull(),
                    "updated_at": FieldValue.serverTimestamp()
                ], forDocument: operationRef)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }

    nonisolated static func guideTodoDocumentData(
        _ payload: TodoGuideTodoCreate,
        actorMemberId: String
    ) -> [String: Any] {
        [
            "title": payload.title,
            "guide_id": payload.guideId,
            "source_guide_id": payload.sourceGuideId,
            "source_guide_item_id": payload.sourceGuideItemId,
            "subscription_id": payload.subscriptionId,
            "guide_version": payload.guideVersion,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": payload.subjectMemberId,
            "anchor_ref": [
                "owner_member_id": payload.anchorRef.ownerMemberId,
                "kind": payload.anchorRef.kind.rawValue
            ],
            "anchor_offset": NSNull(),
            "schedule_rule": encodeScheduleRuleForGuideCreation(payload.scheduleRule) as Any,
            "shift_intent": ["kind": "none"],
            "sort_order": payload.sortOrder,
            "window_start": payload.windowStart,
            "window_end": payload.windowEnd,
            "precision": payload.precision.rawValue,
            "status": TodoStatus.pending.rawValue,
            "memo": NSNull(),
            "completed_at": NSNull(),
            "completed_by": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull(),
            "task_type": payload.taskType?.rawValue as Any? ?? NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId
        ]
    }

    nonisolated static func encodeScheduleRuleForGuideCreation(_ rule: ScheduleRule) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(rule),
              let dictionary = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    nonisolated private static func guideTodoOperationData(_ payload: TodoGuideTodoCreate) -> [String: Any] {
        [
            "id": payload.id,
            "title": payload.title,
            "guide_id": payload.guideId,
            "source_guide_id": payload.sourceGuideId,
            "source_guide_item_id": payload.sourceGuideItemId,
            "subscription_id": payload.subscriptionId,
            "guide_version": payload.guideVersion,
            "subject_member_id": payload.subjectMemberId,
            "anchor_ref": [
                "owner_member_id": payload.anchorRef.ownerMemberId,
                "kind": payload.anchorRef.kind.rawValue
            ],
            "schedule_rule": encodeScheduleRuleForGuideCreation(payload.scheduleRule) as Any,
            "sort_order": payload.sortOrder,
            "window_start": payload.windowStart,
            "window_end": payload.windowEnd,
            "precision": payload.precision.rawValue,
            "task_type": payload.taskType?.rawValue as Any? ?? NSNull()
        ]
    }

    nonisolated private static func guideTodoOperationSnapshot(_ data: [String: Any]) -> TodoGuideTodoCreate? {
        guard let id = data["id"] as? String,
              let title = data["title"] as? String,
              let guideId = data["guide_id"] as? String,
              let sourceGuideId = data["source_guide_id"] as? String,
              let sourceGuideItemId = data["source_guide_item_id"] as? String,
              let subscriptionId = data["subscription_id"] as? String,
              let guideVersion = data["guide_version"] as? Int,
              let subjectMemberId = data["subject_member_id"] as? String,
              let anchorData = data["anchor_ref"] as? [String: Any],
              let ownerMemberId = anchorData["owner_member_id"] as? String,
              let anchorKindRaw = anchorData["kind"] as? String,
              let anchorKind = AnchorKind(rawValue: anchorKindRaw),
              let scheduleRule = decodeScheduleRuleForGuideOperation(data["schedule_rule"]),
              let sortOrder = data["sort_order"] as? Int,
              let windowStart = data["window_start"] as? String,
              let windowEnd = data["window_end"] as? String,
              let precisionRaw = data["precision"] as? String,
              let precision = Precision(rawValue: precisionRaw) else {
            return nil
        }
        let rawTaskType = data["task_type"]
        let taskType: TaskType?
        if rawTaskType is NSNull || rawTaskType == nil {
            taskType = nil
        } else if let value = rawTaskType as? String, let decoded = TaskType(rawValue: value) {
            taskType = decoded
        } else {
            return nil
        }
        return TodoGuideTodoCreate(
            id: id,
            title: title,
            guideId: guideId,
            sourceGuideId: sourceGuideId,
            sourceGuideItemId: sourceGuideItemId,
            subscriptionId: subscriptionId,
            guideVersion: guideVersion,
            subjectMemberId: subjectMemberId,
            anchorRef: AnchorRef(ownerMemberId: ownerMemberId, kind: anchorKind),
            scheduleRule: scheduleRule,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            taskType: taskType
        )
    }

    nonisolated private static func decodeScheduleRuleForGuideOperation(_ value: Any?) -> ScheduleRule? {
        guard let dictionary = value as? [String: Any],
              JSONSerialization.isValidJSONObject(dictionary),
              let data = try? JSONSerialization.data(withJSONObject: dictionary) else {
            return nil
        }
        return try? JSONDecoder().decode(ScheduleRule.self, from: data)
    }

    nonisolated private static func guideSubscriptionData(_ payload: TodoGuideCreatePayload) -> [String: Any] {
        [
            "guide_id": payload.guideId,
            "guide_document_id": payload.guideId,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": payload.subjectMemberId,
            "anchor_ref": [
                "owner_member_id": payload.subjectMemberId,
                "kind": payload.anchorKind.rawValue
            ],
            "guide_version": payload.guideVersion,
            "subscribed_at": FieldValue.serverTimestamp(),
            "unsubscribed_at": NSNull(),
            "pending_upgrade_to": NSNull(),
            "approved_at": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ]
    }

    nonisolated private static func writeMissingGuideTodos(
        transaction: Transaction,
        references: [DocumentReference],
        existing: [DocumentSnapshot],
        payloads: [TodoGuideTodoCreate],
        actorMemberId: String
    ) {
        for (index, reference) in references.enumerated() where !existing[index].exists {
            transaction.setData(guideTodoDocumentData(payloads[index], actorMemberId: actorMemberId), forDocument: reference)
        }
    }

    nonisolated private static func guideActivityData(
        todoIDs: [String],
        actorMemberId: String
    ) -> [String: Any] {
        [
            "action": TodoActivityAction.subscriptionSubscribed.rawValue,
            "created_by": actorMemberId,
            "target_todo_ids": todoIDs,
            "before_snapshot": [],
            "after_snapshot": [],
            "previous_status": NSNull(),
            "created_at": FieldValue.serverTimestamp()
        ]
    }
}
