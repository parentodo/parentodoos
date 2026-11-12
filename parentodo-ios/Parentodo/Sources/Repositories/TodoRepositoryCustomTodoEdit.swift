import Foundation
import FirebaseFirestore

extension TodoRepository {
    func updateCustomTodoDetails(
        familyId: String,
        todoId: String,
        title: String,
        memo: String?,
        actorMemberId: String
    ) async throws {
        try validateActorMemberId(actorMemberId)
        let todoRef = db.collection("family").document(familyId)
            .collection("todos").document(todoId)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                db.runTransaction(
                    Self.makeTodoDetailsTransactionBlock(
                        todoRef: todoRef,
                        title: title,
                        memo: memo,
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
        } catch {
            // Only the missing-document mapping is shared with archive; it is notFound, not stale.
            throw Self.clientLifecycleError(error, target: .archive)
        }
    }

    nonisolated static func todoDetailsFields(
        title: String,
        memo: String?,
        actorMemberId: String
    ) -> [String: Any] {
        [
            "title": title,
            "memo": memo.map { $0 as Any } ?? NSNull(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId
        ]
    }

    nonisolated static func makeTodoDetailsTransactionBlock(
        todoRef: DocumentReference,
        title: String,
        memo: String?,
        actorMemberId: String
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [todoRef, title, memo, actorMemberId] transaction, errorPointer in
            do {
                guard try transaction.getDocument(todoRef).data() != nil else {
                    throw TodoClientLifecycleTransactionError.notFound
                }
                transaction.updateData(
                    todoDetailsFields(title: title, memo: memo, actorMemberId: actorMemberId),
                    forDocument: todoRef
                )
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }
}
