import Foundation
import os
import FirebaseFirestore

private struct GuideOperationTransactionContext {
    let operation: TodoMutationOperation
    let payload: TodoGuideCreatePayload
    let subscriptionRef: TodoSyncDocumentPath
    let todoRefs: [TodoSyncDocumentPath]
    let actorName: String
}

extension TodoRepository {
    /// SR-029 (Q-11): `today` is the device today at send time. GuideCreatePlan alone drops the
    /// items that ended before it (GR-03); when none is left the operation is acknowledged with
    /// no write, as `FamilyDataStore.createFromGuide` adds nothing for such a Guide. The block
    /// sets `addedNothing` only then, so the caller can leave the S-6 notice once the transaction commits.
    nonisolated static func makeGuideOperationTransactionBlock(
        operationRef: TodoSyncDocumentPath,
        familyRef: TodoSyncDocumentPath,
        today: String,
        addedNothing: OSAllocatedUnfairLock<Bool>
    ) -> TodoSyncTransactionBody {
        { [operationRef, familyRef, addedNothing] transaction in
            let result = try applyGuideOperationTransaction(
                transaction: transaction,
                operationRef: operationRef,
                familyRef: familyRef,
                today: today
            )
            addedNothing.withLock { $0 = result }
        }
    }

    nonisolated private static func applyGuideOperationTransaction(
        transaction: any TodoSyncTransaction,
        operationRef: TodoSyncDocumentPath,
        familyRef: TodoSyncDocumentPath,
        today: String
    ) throws -> Bool {
        guard let context = try guideOperationTransactionContext(
            transaction: transaction,
            operationRef: operationRef,
            familyRef: familyRef
        ) else {
            return false
        }
        let subscription = try transaction.getDocument(context.subscriptionRef)
        let existingTodoIds = Set(try context.todoRefs.map { try transaction.getDocument($0) }
            .filter(\.exists)
            .map(\.documentID))
        let decision = GuideCreatePlan.plan(
            existing: guideSubscriptionSnapshot(subscription),
            existingTodoIds: existingTodoIds,
            payload: context.payload,
            today: today
        )
        // At the drain GR-10 and GR-05 are decided before GR-03, so a refusal wins over all-ended.
        // FamilyDataStore.createFromGuide checks all-ended first and makes no anchor or range check,
        // so the same Guide added when every item has already ended shows S-6 there and is never queued.
        if case .allEnded = decision {
            acknowledgeGuideOperation(transaction: transaction, operationRef: operationRef)
            return true
        }
        let todoIds = try applyGuideCreateDecision(decision, transaction: transaction, context: context)
        // A restored subscription keeps the version an upgrade gave it, and the
        // rules require every backfilled Todo to carry that same version.
        let guideVersion = subscription.data()?["guide_version"] as? Int
            ?? context.payload.guideVersion
        writeGuideTodos(
            todoIds,
            transaction: transaction,
            context: context,
            guideVersion: guideVersion
        )
        acknowledgeGuideOperation(transaction: transaction, operationRef: operationRef)
        return false
    }

    /// A queued Guide add created no Todo: every item ended before this late send (S-6), or the add
    /// was refused or rejected. Home tells the parent who added it, now or at the next launch.
    func recordGuideEndedNotice(
        for operation: TodoMutationOperation,
        familyId: String,
        outcome: GuideAddOutcome = .itemsEnded
    ) {
        guard let payload = operation.guideCreatePayload else { return }
        guideEndedNotices.record(GuideEndedNotice(
            familyId: familyId,
            guideId: payload.guideId,
            guideTitle: GuideLoader.load(id: payload.guideId)?.displayTitle ?? payload.guideId,
            outcome: outcome
        ))
    }

    /// GR-05 and GR-10 refusals reach the drain as `invalidRequest` carrying the refusal's raw value.
    nonisolated static func guideAddOutcome(rejectedBy error: Error) -> GuideAddOutcome {
        if case .invalidRequest(let reason)? = error as? TodoLifecycleAPIError,
           let refusal = GuideCreateRefusal(rawValue: reason) {
            return .refused(refusal)
        }
        return .rejected(operationErrorCode(for: error))
    }

    /// Writes the subscription side of the decision and returns the Todo ids to write.
    nonisolated private static func applyGuideCreateDecision(
        _ decision: GuideCreateDecision,
        transaction: any TodoSyncTransaction,
        context: GuideOperationTransactionContext
    ) throws -> [String] {
        switch decision {
        case .refuse(let refusal):
            throw TodoLifecycleAPIError.invalidRequest(refusal.rawValue)
        case .allEnded:
            return []
        case .createSubscription(let ids):
            transaction.setData(guideSubscriptionData(context.payload), forDocument: context.subscriptionRef)
            return ids
        case .reactivate(let ids):
            reactivateGuideSubscription(transaction: transaction, subscriptionRef: context.subscriptionRef)
            return ids
        case .writeMissing(let ids):
            return ids
        }
    }

    nonisolated private static func guideSubscriptionSnapshot(
        _ subscription: TodoSyncDocumentSnapshot
    ) -> GuideSubscriptionSnapshot? {
        guard subscription.exists else { return nil }
        let data = subscription.data()
        return GuideSubscriptionSnapshot(
            anchor: data?["anchor_backfill"] as? String == GuideAnchorBackfill.conflict.rawValue
                ? nil
                : GuideAnchor(firestoreData: data?["anchor"]),
            isUnsubscribed: needsGuideSubscriptionResubscribe(data)
        )
    }

    nonisolated private static func guideOperationTransactionContext(
        transaction: any TodoSyncTransaction,
        operationRef: TodoSyncDocumentPath,
        familyRef: TodoSyncDocumentPath
    ) throws -> GuideOperationTransactionContext? {
        let snapshot = try transaction.getDocument(operationRef)
        guard let operation = operationFromDocument(
            id: snapshot.documentID,
            familyId: familyRef.documentID,
            data: snapshot.data()
        ), operation.type == .guideCreate,
           operation.state == .queued,
           let payload = operation.guideCreatePayload else {
            return nil
        }
        let subscriptionRef = familyRef.collection("guideSubscriptions").document(payload.subscriptionId)
        let todoRefs = payload.todoCreates.map { familyRef.collection("todos").document($0.id) }
        let actor = try transaction.getDocument(
            familyRef.collection("members").document(operation.actorMemberId)
        )
        guard let actorData = actor.data(),
              actorData["user_id"] as? String == operation.actorUID,
              actorData["role"] as? String == MemberRole.parent.rawValue,
              actorData["archived_at"] is NSNull || actorData["archived_at"] == nil,
              actorData["deleted_at"] is NSNull || actorData["deleted_at"] == nil else {
            throw NSError(
                domain: "TodoRepository",
                code: 16,
                userInfo: [NSLocalizedDescriptionKey: "The authenticated Member is unavailable."]
            )
        }
        // Onboarding creates the parent member with an empty name, so a display
        // name is not part of the actor contract; requiring one blocks every
        // guide-create drain forever.
        let actorName = (actorData["name"] as? String) ?? ""
        return GuideOperationTransactionContext(
            operation: operation,
            payload: payload,
            subscriptionRef: subscriptionRef,
            todoRefs: todoRefs,
            actorName: actorName
        )
    }

    nonisolated private static func reactivateGuideSubscription(
        transaction: any TodoSyncTransaction,
        subscriptionRef: TodoSyncDocumentPath
    ) {
        // H7b: resubscribe restores the same document. The rules admit exactly these
        // keys, and the server treats `active: false` as still unsubscribed.
        transaction.updateData(
            [
                "unsubscribed_at": NSNull(),
                "active": true,
                "updated_at": FieldValue.serverTimestamp()
            ],
            forDocument: subscriptionRef
        )
    }

    nonisolated static func needsGuideSubscriptionResubscribe(_ data: [String: Any]?) -> Bool {
        guard let unsubscribedAt = data?["unsubscribed_at"], !(unsubscribedAt is NSNull) else {
            return false
        }
        return true
    }

    nonisolated private static func acknowledgeGuideOperation(
        transaction: any TodoSyncTransaction,
        operationRef: TodoSyncDocumentPath
    ) {
        transaction.updateData(Self.mutationAcknowledgementUpdate(), forDocument: operationRef)
    }

    // The rules accept an acknowledgement only when it changes state,
    // last_error_code and updated_at. Bumping attempt_count violates
    // validOperationAcknowledgement() and rolls the whole transaction back.
    nonisolated static func mutationAcknowledgementUpdate() -> [String: Any] {
        [
            "state": TodoMutationState.acknowledged.rawValue,
            "last_error_code": NSNull(),
            "updated_at": FieldValue.serverTimestamp()
        ]
    }

    nonisolated static func guideSubscriptionData(_ payload: TodoGuideCreatePayload) -> [String: Any] {
        var data: [String: Any] = [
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
        if let anchor = payload.anchor { data["anchor"] = anchor.firestoreData }
        return data
    }

    /// F14: each write looks its payload and document up by Todo id, never by position.
    nonisolated private static func writeGuideTodos(
        _ todoIds: [String],
        transaction: any TodoSyncTransaction,
        context: GuideOperationTransactionContext,
        guideVersion: Int
    ) {
        let creates = Dictionary(context.payload.todoCreates.map { ($0.id, $0) }) { first, _ in first }
        let references = Dictionary(context.todoRefs.map { ($0.documentID, $0) }) { first, _ in first }
        for id in todoIds {
            guard let create = creates[id], let reference = references[id] else {
                preconditionFailure("Guide create plan named Todo \(id), which its payload does not hold")
            }
            transaction.setData(
                guideTodoDocumentData(
                    create,
                    actorMemberId: context.operation.actorMemberId,
                    guideVersion: guideVersion
                ),
                forDocument: reference
            )
        }
    }
}
