import Foundation
import FirebaseFirestore

struct TodoDetailsWindow: Sendable, Equatable {
    let start: String
    let end: String
    let precision: Precision
    /// Kept for a day window so the document cannot keep a due time on another day.
    let dueAt: Date?
}

struct TodoDetailsSubject: Sendable, Equatable {
    let kind: SubjectKind
    let memberId: String?
}

extension TodoRepositoryProtocol {
    func updateCustomTodoDetails(
        familyId: String,
        todoId: String,
        title: String,
        memo: String?,
        window: TodoDetailsWindow?,
        subject: TodoDetailsSubject?,
        actorMemberId: String
    ) async throws {
        try await updateCustomTodoDetails(
            familyId: familyId,
            todoId: todoId,
            title: title,
            memo: memo,
            actorMemberId: actorMemberId
        )
    }
}

extension TodoRepository {
    func updateCustomTodoDetails(
        familyId: String,
        todoId: String,
        title: String,
        memo: String?,
        actorMemberId: String
    ) async throws {
        try await updateCustomTodoDetails(
            familyId: familyId,
            todoId: todoId,
            title: title,
            memo: memo,
            window: nil,
            subject: nil,
            actorMemberId: actorMemberId
        )
    }

    func updateCustomTodoDetails(
        familyId: String,
        todoId: String,
        title: String,
        memo: String?,
        window: TodoDetailsWindow?,
        subject: TodoDetailsSubject?,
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
                        window: window,
                        subject: subject,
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
        actorMemberId: String,
        window: TodoDetailsWindow? = nil,
        // A day window keeps its due time; leaving day must clear it or the document
        // would break the due_at/precision pair the create path enforces.
        subject: TodoDetailsSubject? = nil
    ) -> [String: Any] {
        var fields: [String: Any] = [
            "title": title,
            "memo": memo.map { $0 as Any } ?? NSNull(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId
        ]
        if let window {
            fields["window_start"] = window.start
            fields["window_end"] = window.end
            fields["precision"] = window.precision.rawValue
            fields["shift_intent"] = [
                "kind": "pinned",
                "start": window.start,
                "end": window.end,
                "precision": window.precision.rawValue
            ]
            if window.precision == .day {
                fields["due_at"] = window.dueAt.map { Timestamp(date: $0) } ?? NSNull()
            } else {
                fields["due_at"] = NSNull()
            }
        }
        if let subject {
            fields["subject_kind"] = subject.kind.rawValue
            fields["subject_member_id"] = subject.memberId.map { $0 as Any } ?? NSNull()
        }
        return fields
    }

    nonisolated static func makeTodoDetailsTransactionBlock(
        todoRef: DocumentReference,
        title: String,
        memo: String?,
        window: TodoDetailsWindow?,
        subject: TodoDetailsSubject?,
        actorMemberId: String
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [todoRef, title, memo, window, subject, actorMemberId] transaction, errorPointer in
            do {
                guard try transaction.getDocument(todoRef).data() != nil else {
                    throw TodoClientLifecycleTransactionError.notFound
                }
                transaction.updateData(
                    todoDetailsFields(
                        title: title,
                        memo: memo,
                        actorMemberId: actorMemberId,
                        window: window,
                        subject: subject
                    ),
                    forDocument: todoRef
                )
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }
}
