import Foundation
import FirebaseFirestore

// MARK: - Guide lifecycle operations

extension TodoRepository {

    /// Unsubscribe a guide subscription group without cascading into Todo
    /// lifecycle. Integration scenarios keep pending Todos visible/history-safe
    /// and create only missing gap Todos on a later resubscribe path.
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        let familyRef = db.collection("family").document(familyId)
        let batch = db.batch()

        for subscription in guide.guideSubscriptions {
            batch.updateData([
                "unsubscribed_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: familyRef.collection("guideSubscriptions").document(subscription.id))
        }

        try await batch.commit()
    }

    /// Approve a pending guide version and migrate eligible active rule Todos
    /// to the approved payload in-place.
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        let loadGuidePayload = TodoRepositoryGuideUpgradePayloadProvider.load
        guard let approvedGuide = loadGuidePayload(guide.sourceGuideId, toVersion) else {
            throw GuideUpgradeMigrationError.missingApprovedPayload(guideId: guide.sourceGuideId, version: toVersion)
        }
        let previousGuide = loadGuidePayload(guide.sourceGuideId, guide.guideVersion)
        if let previousGuide, !guideUpgradeHasMaterialPublicationChange(previousGuide, approvedGuide) {
            try await clearPendingGuideUpgrade(familyId: familyId, guide: guide)
            return
        }
        let currentGuide = guideUpgradeCurrentGuide(
            from: previousGuide,
            approvedGuide: approvedGuide
        )
        let familyRef = db.collection("family").document(familyId)
        let activitiesCollection = familyRef.collection("activities")
        let batch = db.batch()

        for subscription in guide.guideSubscriptions {
            batch.updateData([
                "guide_version": toVersion,
                "pending_upgrade_to": NSNull(),
                "approved_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: familyRef.collection("guideSubscriptions").document(subscription.id))

            let todoDocs = try await familyRef.collection("todos")
                .whereField("subscription_id", isEqualTo: subscription.id)
                .getDocuments()
            let anchorDate = try await guideUpgradeAnchorDate(
                familyRef: familyRef,
                subscription: subscription,
                approvedGuide: approvedGuide
            )
            let migrationContext = GuideUpgradeTodoMigrationContext(
                batch: batch,
                currentGuide: currentGuide,
                approvedGuide: approvedGuide,
                anchorDate: anchorDate,
                toVersion: toVersion
            )
            var activityUpdates: [TodoRepositoryPreparedActivityUpdate] = []
            for doc in todoDocs.documents {
                if let update = try appendGuideUpgradeTodoMigration(doc: doc, context: migrationContext) {
                    activityUpdates.append(update)
                }
            }

            if !activityUpdates.isEmpty {
                batch.setData(
                    TodoRepository.activityDataForTransaction(
                        action: .guideUpgradeApplied,
                        actorMemberId: subscription.subjectMemberId ?? "system-guide-upgrade",
                        before: activityUpdates.map(\.before),
                        after: activityUpdates.map(\.after)
                    ),
                    forDocument: activitiesCollection.document()
                )
            }
        }

        try await batch.commit()
    }

    private func clearPendingGuideUpgrade(familyId: String, guide: GuideRecord) async throws {
        let familyRef = db.collection("family").document(familyId)
        let batch = db.batch()
        for subscription in guide.guideSubscriptions {
            batch.updateData([
                "pending_upgrade_to": NSNull(),
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: familyRef.collection("guideSubscriptions").document(subscription.id))
        }
        try await batch.commit()
    }

    private func appendGuideUpgradeTodoMigration(
        doc: QueryDocumentSnapshot,
        context: GuideUpgradeTodoMigrationContext
    ) throws -> TodoRepositoryPreparedActivityUpdate? {
        let migration = try guideUpgradeTodoMigration(
            data: doc.data(),
            currentGuide: context.currentGuide,
            approvedGuide: context.approvedGuide,
            anchorDate: context.anchorDate,
            toVersion: context.toVersion
        )
        guard let before = TodoRepository.todoFromTransactionData(id: doc.documentID, data: doc.data()) else {
            return nil
        }
        switch migration {
        case .noChange:
            return nil
        case .update(let fields), .archive(let fields):
            context.batch.updateData(fields, forDocument: doc.reference)
            return TodoRepositoryPreparedActivityUpdate(
                ref: doc.reference,
                before: before,
                fields: fields,
                after: TodoRepository.todoByApplyingFirestoreFieldsForTransaction(fields, to: before)
            )
        }
    }

    func guideUpgradeTodoMigration(
        data: [String: Any],
        currentGuide: Guide?,
        approvedGuide: Guide,
        anchorDate: Date,
        toVersion: Int
    ) throws -> GuideUpgradeTodoMigration {
        guard let rawStatus = data["status"] as? String,
              TodoStatus(rawValue: rawStatus)?.isActive == true,
              !isPinnedShiftIntent(data["shift_intent"]),
              let sourceItemId = data["source_guide_item_id"] as? String
        else { return .noChange }

        let currentItem = currentGuide?.items.first { $0.id == sourceItemId }
        guard let approvedItem = approvedGuide.items.first(where: { $0.id == sourceItemId }) else {
            guard !shouldPreserveUserModifiedGuideTodo(data: data, currentItem: currentItem) else { return .noChange }
            return .archive(guideRuleRemovedMigrationFields(rawStatus: rawStatus))
        }

        guard !shouldPreserveUserModifiedGuideTodo(data: data, currentItem: currentItem) else { return .noChange }
        if let currentItem, !hasMaterialGuideItemChange(currentItem: currentItem, approvedItem: approvedItem) {
            return .noChange
        }
        return .update(try guideUpgradeTodoFields(
            data: data,
            approvedItem: approvedItem,
            currentItem: currentItem,
            anchorDate: anchorDate,
            toVersion: toVersion
        ))
    }

    private func guideRuleRemovedMigrationFields(rawStatus: String) -> [String: Any] {
        [
            "status": TodoStatus.archived.rawValue,
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "previous_status": rawStatus == TodoStatus.open.rawValue
                ? TodoStatus.pending.rawValue
                : rawStatus,
            "pending_purge_at": Calendar(identifier: .gregorian)
                .date(byAdding: .day, value: 30, to: Date()) ?? Date(),
            "updated_at": FieldValue.serverTimestamp()
        ]
    }

    private func guideUpgradeAnchorDate(
        familyRef: DocumentReference,
        subscription: GuideSubscription,
        approvedGuide: Guide
    ) async throws -> Date {
        let memberId = subscription.anchorRef?.memberId ?? subscription.subjectMemberId
        guard let memberId else { throw GuideUpgradeMigrationError.missingAnchorMember }
        let memberDoc = try await familyRef.collection("members").document(memberId).getDocument()
        guard let data = memberDoc.data(),
              let birthDate = (data["birth_date"] as? Timestamp)?.dateValue() else {
            throw GuideUpgradeMigrationError.missingAnchorDate(memberId: memberId)
        }
        return ScheduleResolver.resolveAnchorDate(
            anchorType: approvedGuide.anchorType,
            birthDate: birthDate,
            isBorn: data["is_born"] as? Bool ?? true,
            schoolSystem: approvedGuide.schoolSystem
        )
    }

    private func guideUpgradeTodoFields(
        data: [String: Any],
        approvedItem: GuideItem,
        currentItem: GuideItem?,
        anchorDate: Date,
        toVersion: Int
    ) throws -> [String: Any] {
        var window = ScheduleResolver.resolve(anchor: anchorDate, rule: approvedItem.scheduleRule)
        if case .relativeOffset(let offset) = decodeShiftIntent(data["shift_intent"]) {
            try ScheduleShiftService.validateShiftOffset(offset)
            window = ResolvedWindow(
                windowStart: ScheduleShiftService.addOffset(offset, to: window.windowStart),
                windowEnd: ScheduleShiftService.addOffset(offset, to: window.windowEnd),
                precision: window.precision,
                dueAt: nil
            )
        }

        var fields: [String: Any] = [
            "title": approvedItem.title,
            "guide_version": toVersion,
            "window_start": window.windowStart,
            "window_end": window.windowEnd,
            "precision": window.precision.rawValue,
            "updated_at": FieldValue.serverTimestamp()
        ]
        fields["task_type"] = approvedItem.taskType?.rawValue as Any? ?? NSNull()
        if let ruleData = encodeScheduleRule(approvedItem.scheduleRule) {
            fields["schedule_rule"] = ruleData
        }
        if shouldRestampRuleSortOrder(data: data, currentItem: currentItem) {
            fields["sort_order"] = approvedItem.sortOrder
        }
        return fields
    }

    private func shouldPreserveUserModifiedGuideTodo(data: [String: Any], currentItem: GuideItem?) -> Bool {
        guard let currentItem else { return false }
        return hasUserModifiedTitle(data: data, currentItem: currentItem)
            || hasUserModifiedScheduleRule(data: data, currentItem: currentItem)
            || hasUserModifiedTaskType(data: data, currentItem: currentItem)
    }

    private func hasUserModifiedTitle(data: [String: Any], currentItem: GuideItem) -> Bool {
        guard let title = data["title"] as? String else { return false }
        return title != currentItem.title
    }

    private func hasUserModifiedScheduleRule(data: [String: Any], currentItem: GuideItem) -> Bool {
        guard let scheduleRule = decodeScheduleRule(data["schedule_rule"]) else { return false }
        return scheduleRule != currentItem.scheduleRule
    }

    private func hasUserModifiedTaskType(data: [String: Any], currentItem: GuideItem) -> Bool {
        let taskType = (data["task_type"] as? String).flatMap(TaskType.init(rawValue:))
        return taskType != currentItem.taskType
    }

    private func shouldRestampRuleSortOrder(data: [String: Any], currentItem: GuideItem?) -> Bool {
        guard let currentItem else { return true }
        return data["sort_order"] as? Int == currentItem.sortOrder
    }

    private func hasMaterialGuideItemChange(currentItem: GuideItem, approvedItem: GuideItem) -> Bool {
        currentItem.title != approvedItem.title
            || currentItem.scheduleRule != approvedItem.scheduleRule
            || currentItem.sortOrder != approvedItem.sortOrder
            || currentItem.taskType != approvedItem.taskType
    }

    private func guideUpgradeCurrentGuide(from candidate: Guide?, approvedGuide: Guide) -> Guide? {
        guard let candidate else { return nil }
        return guideUpgradeHasMaterialPublicationChange(candidate, approvedGuide) ? candidate : nil
    }

    func guideUpgradeHasMaterialPublicationChange(_ lhs: Guide, _ rhs: Guide) -> Bool {
        lhs.items.map(guideUpgradePublicationKey) != rhs.items.map(guideUpgradePublicationKey)
    }

    private func guideUpgradePublicationKey(_ item: GuideItem) -> GuideUpgradePublicationKey {
        GuideUpgradePublicationKey(
            id: item.id,
            title: item.title,
            scheduleRule: item.scheduleRule,
            sortOrder: item.sortOrder,
            taskType: item.taskType
        )
    }

    // swiftlint:disable:next function_parameter_count
    func appendGuideTodoCreation(
        resolvedItem: ResolvedGuideTodoItem,
        familyRef: DocumentReference,
        subscriptionId: String,
        batch: WriteBatch,
        guide: Guide,
        memberId: String,
        anchorRef: AnchorRef
    ) throws {
        let item = resolvedItem.item
        let todoRef = familyRef.collection("todos").document()
        try validateGuideTodoCreate(
            todoId: todoRef.documentID,
            item: item,
            memberId: memberId,
            guideId: guide.id,
            subscriptionId: subscriptionId,
            anchorRef: anchorRef
        )

        let data = guideTodoData(
            item: item,
            window: resolvedItem.window,
            guide: guide,
            subscriptionId: subscriptionId,
            memberId: memberId,
            anchorRef: anchorRef
        )
        batch.setData(data, forDocument: todoRef)
        appendGuideTodoCreatedActivity(
            data: data,
            todoId: todoRef.documentID,
            familyRef: familyRef,
            batch: batch,
            memberId: memberId
        )
    }

    private func appendGuideTodoCreatedActivity(
        data: [String: Any],
        todoId: String,
        familyRef: DocumentReference,
        batch: WriteBatch,
        memberId: String
    ) {
        guard let createdTodo = todoFromData(id: todoId, data: data) else { return }
        batch.setData(
            activityData(
                action: .todoCreated,
                actorMemberId: memberId,
                before: [],
                after: [createdTodo]
            ),
            forDocument: familyRef.collection("activities").document()
        )
    }

    private func guideTodoData(
        item: GuideItem,
        window: ResolvedWindow,
        guide: Guide,
        subscriptionId: String,
        memberId: String,
        anchorRef: AnchorRef
    ) -> [String: Any] {
        var data = guideTodoBaseData(
            item: item,
            window: window,
            guide: guide,
            subscriptionId: subscriptionId,
            memberId: memberId,
            anchorRef: anchorRef
        )
        if let ruleData = encodeScheduleRule(item.scheduleRule) {
            data["schedule_rule"] = ruleData
        }
        return data
    }

    private func guideTodoBaseData(
        item: GuideItem,
        window: ResolvedWindow,
        guide: Guide,
        subscriptionId: String,
        memberId: String,
        anchorRef: AnchorRef
    ) -> [String: Any] {
        [
            "guide_id": guide.id,
            "source_guide_id": guide.id,
            "source_guide_item_id": item.id,
            "subscription_id": subscriptionId,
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
            "previous_status": NSNull(),
            "task_type": item.taskType?.rawValue as Any? ?? NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": memberId,
            "completed_by": NSNull()
        ]
    }
}

private enum GuideUpgradeMigrationError: LocalizedError {
    case missingApprovedPayload(guideId: String, version: Int)
    case missingAnchorMember
    case missingAnchorDate(memberId: String)

    var errorDescription: String? {
        switch self {
        case .missingApprovedPayload(let guideId, let version):
            return "Approved guide version \(version) is unavailable for guide \(guideId)."
        case .missingAnchorMember:
            return "This guide subscription is missing the member needed to migrate its schedule."
        case .missingAnchorDate(let memberId):
            return "Member \(memberId) is missing the anchor date needed to migrate this guide."
        }
    }
}

private struct GuideUpgradePublicationKey: Equatable {
    let id: String
    let title: String
    let scheduleRule: ScheduleRule
    let sortOrder: Int
    let taskType: TaskType?
}

private struct GuideUpgradeTodoMigrationContext {
    let batch: WriteBatch
    let currentGuide: Guide?
    let approvedGuide: Guide
    let anchorDate: Date
    let toVersion: Int
}

enum GuideUpgradeTodoMigration {
    case noChange
    case update([String: Any])
    case archive([String: Any])
}
