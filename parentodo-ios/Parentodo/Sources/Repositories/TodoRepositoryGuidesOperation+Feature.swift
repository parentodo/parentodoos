import Foundation
import FirebaseFirestore

private struct GuideTodoWriteContext {
    let references: [DocumentReference]
    let existingSnapshots: [DocumentSnapshot]
    let payloads: [TodoGuideTodoCreate]
    let actorMemberId: String
    let guideVersion: Int
}

private struct GuideOperationTransactionContext {
    let operation: TodoMutationOperation
    let payload: TodoGuideCreatePayload
    /// The queued creates whose window has not ended on the send day, in payload order.
    let todoCreates: [TodoGuideTodoCreate]
    let subscriptionRef: DocumentReference
    let todoRefs: [DocumentReference]
    let actorName: String
}

extension TodoRepository {
    /// SR-029 (Q-11): `today` is the device today at send time. Items that ended before it
    /// are not written; when none is left the operation is acknowledged with no write, as
    /// `FamilyDataStore.createFromGuide` adds nothing for such a Guide. The block returns
    /// true only then, so the caller can leave the S-6 notice once the transaction commits.
    nonisolated static func makeGuideOperationTransactionBlock(
        operationRef: DocumentReference,
        familyRef: DocumentReference,
        today: String
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [operationRef, familyRef] transaction, errorPointer in
            do {
                return try applyGuideOperationTransaction(
                    transaction: transaction,
                    operationRef: operationRef,
                    familyRef: familyRef,
                    today: today
                )
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    nonisolated private static func applyGuideOperationTransaction(
        transaction: Transaction,
        operationRef: DocumentReference,
        familyRef: DocumentReference,
        today: String
    ) throws -> Bool {
        guard let context = try guideOperationTransactionContext(
            transaction: transaction,
            operationRef: operationRef,
            familyRef: familyRef,
            today: today
        ) else {
            return false
        }
        guard !context.todoCreates.isEmpty else {
            acknowledgeGuideOperation(transaction: transaction, operationRef: operationRef)
            return true
        }
        let subscription = try transaction.getDocument(context.subscriptionRef)
        let existingTodos = try context.todoRefs.map { try transaction.getDocument($0) }
        // A restored subscription keeps the version an upgrade gave it, and the
        // rules require every backfilled Todo to carry that same version.
        let guideVersion = subscription.data()?["guide_version"] as? Int
            ?? context.payload.guideVersion
        applyGuideSubscription(
            transaction: transaction,
            context: context,
            subscription: subscription
        )
        writeMissingGuideTodos(
            transaction: transaction,
            context: GuideTodoWriteContext(
                references: context.todoRefs,
                existingSnapshots: existingTodos,
                payloads: context.todoCreates,
                actorMemberId: context.operation.actorMemberId,
                guideVersion: guideVersion
            )
        )
        acknowledgeGuideOperation(transaction: transaction, operationRef: operationRef)
        return false
    }

    /// S-6: every item ended before this late send, so nothing was added; Home tells the user.
    func recordGuideEndedNotice(for operation: TodoMutationOperation, familyId: String) {
        guard let payload = operation.guideCreatePayload else { return }
        guideEndedNotices.record(GuideEndedNotice(
            familyId: familyId,
            guideId: payload.guideId,
            guideTitle: GuideLoader.load(id: payload.guideId)?.displayTitle ?? payload.guideId
        ))
    }

    nonisolated private static func guideOperationTransactionContext(
        transaction: Transaction,
        operationRef: DocumentReference,
        familyRef: DocumentReference,
        today: String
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
        let todoCreates = GuideCreationItems.unended(payload.todoCreates, today: today)
        let todoRefs = todoCreates.map { familyRef.collection("todos").document($0.id) }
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
            todoCreates: todoCreates,
            subscriptionRef: subscriptionRef,
            todoRefs: todoRefs,
            actorName: actorName
        )
    }

    nonisolated private static func applyGuideSubscription(
        transaction: Transaction,
        context: GuideOperationTransactionContext,
        subscription: DocumentSnapshot
    ) {
        guard subscription.exists else {
            transaction.setData(guideSubscriptionData(context.payload), forDocument: context.subscriptionRef)
            return
        }
        guard needsGuideSubscriptionResubscribe(subscription.data()) else { return }
        // H7b: resubscribe restores the same document. The rules admit exactly these
        // keys, and the server treats `active: false` as still unsubscribed.
        transaction.updateData(
            [
                "unsubscribed_at": NSNull(),
                "active": true,
                "updated_at": FieldValue.serverTimestamp()
            ],
            forDocument: context.subscriptionRef
        )
    }

    nonisolated static func needsGuideSubscriptionResubscribe(_ data: [String: Any]?) -> Bool {
        guard let unsubscribedAt = data?["unsubscribed_at"], !(unsubscribedAt is NSNull) else {
            return false
        }
        return true
    }

    nonisolated private static func acknowledgeGuideOperation(
        transaction: Transaction,
        operationRef: DocumentReference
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

    nonisolated private static func writeMissingGuideTodos(
        transaction: Transaction,
        context: GuideTodoWriteContext
    ) {
        for (index, reference) in context.references.enumerated()
        where !context.existingSnapshots[index].exists {
            transaction.setData(
                guideTodoDocumentData(
                    context.payloads[index],
                    actorMemberId: context.actorMemberId,
                    guideVersion: context.guideVersion
                ),
                forDocument: reference
            )
        }
    }
}
