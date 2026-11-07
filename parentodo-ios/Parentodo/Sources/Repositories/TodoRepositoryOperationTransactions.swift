import Foundation
import FirebaseFirestore

extension TodoRepository {
    func drainCustomTodoCreate(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationResult {
        guard let payload = operation.customTodoCreatePayload else {
            throw TodoRepositoryMutationError.invalidPayload
        }
        guard let lifecycleAPI else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        let resolution = try await lifecycleAPI.resolveCustomTodoWindow(
            operationId: operation.id,
            payload: payload
        )
        let familyRef = db.collection("family").document(familyId)
        let operationRef = familyRef.collection("operations").document(operation.id)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            db.runTransaction(
                Self.makeCustomTodoOperationTransactionBlock(
                    operationRef: operationRef,
                    familyRef: familyRef,
                    window: resolution.window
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
        let now = Date()
        return TodoMutationResult(updatedAt: now, activityId: nil, acknowledgedAt: now)
    }

    nonisolated static func makeCustomTodoOperationTransactionBlock(
        operationRef: DocumentReference,
        familyRef: DocumentReference,
        window: CustomTodoResolvedWindow
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [operationRef, familyRef, window] transaction, errorPointer in
            do {
                try applyCustomTodoOperation(
                    transaction: transaction,
                    operationRef: operationRef,
                    familyRef: familyRef,
                    window: window
                )
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }

    nonisolated private static func applyCustomTodoOperation(
        transaction: Transaction,
        operationRef: DocumentReference,
        familyRef: DocumentReference,
        window: CustomTodoResolvedWindow
    ) throws {
        let snapshot = try transaction.getDocument(operationRef)
        guard let operation = operationFromDocument(
            id: snapshot.documentID,
            familyId: familyRef.documentID,
            data: snapshot.data()
        ), operation.type == .customTodoCreate,
              operation.state == .queued,
              let payload = operation.customTodoCreatePayload else {
            return
        }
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
        let plans = CustomTodoDocumentBuilder.plans(
            operationId: operation.id,
            payload: payload,
            window: window
        )
        let references = plans.map { familyRef.collection("todos").document($0.todoId) }
        let existing = try references.map { try transaction.getDocument($0) }
        for (index, plan) in plans.enumerated() where !existing[index].exists {
            transaction.setData(
                customTodoDocumentData(plan, actorMemberId: operation.actorMemberId),
                forDocument: references[index]
            )
        }
        transaction.updateData(Self.mutationAcknowledgementUpdate(), forDocument: operationRef)
    }

    nonisolated static func customTodoDocumentData(
        _ plan: CustomTodoDocumentPlan,
        actorMemberId: String
    ) -> [String: Any] {
        plan.values(
            actorMemberId: actorMemberId,
            dueAtValue: plan.dueAt.map { Timestamp(date: $0) as Any } ?? NSNull(),
            createdAt: FieldValue.serverTimestamp(),
            updatedAt: FieldValue.serverTimestamp()
        )
    }

    nonisolated static func makeOperationAcknowledgementTransactionBlock(
        operationRef: DocumentReference,
        familyId: String
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [operationRef, familyId] transaction, errorPointer in
            do {
                let snapshot = try transaction.getDocument(operationRef)
                guard let current = operationFromDocument(
                    id: snapshot.documentID,
                    familyId: familyId,
                    data: snapshot.data()
                ), current.state == .queued else {
                    return nil
                }
                transaction.updateData([
                    "state": TodoMutationState.acknowledged.rawValue,
                    "last_error_code": NSNull(),
                    "updated_at": FieldValue.serverTimestamp()
                ], forDocument: operationRef)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }
}
