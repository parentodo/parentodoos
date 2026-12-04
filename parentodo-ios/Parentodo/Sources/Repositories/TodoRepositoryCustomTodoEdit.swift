import Foundation
import FirebaseFirestore

struct TodoDetailsWindow: Sendable, Equatable {
    let start: String
    let end: String
    let precision: Precision
    /// Kept for a day window so the document cannot keep a due time on another day.
    let dueAt: Date?
    /// The civil today the form checked this window against (SR-074).
    let today: String
}

extension TodoDetailsWindow {
    /// The edit's window from the resolved chip selection, so the form never reads the window fields.
    init(window: ResolvedWindow, today: String) {
        self.init(
            start: window.windowStart,
            end: window.windowEnd,
            precision: window.precision,
            dueAt: window.dueAt,
            today: today
        )
    }
}

struct TodoDetailsSubject: Sendable, Equatable {
    let kind: SubjectKind
    let memberId: String?
}

/// One edit request, so the protocol stays inside the linter's parameter budget.
struct TodoDetailsEdit: Sendable {
    let familyId: String
    let todoId: String
    let title: String
    let memo: String?
    let window: TodoDetailsWindow?
    let subject: TodoDetailsSubject?
    let actorMemberId: String
}

extension TodoRepositoryProtocol {
    func updateCustomTodoDetails(
        familyId: String,
        todoId: String,
        title: String,
        memo: String?,
        actorMemberId: String
    ) async throws {
        try await updateCustomTodoDetails(
            TodoDetailsEdit(
                familyId: familyId,
                todoId: todoId,
                title: title,
                memo: memo,
                window: nil,
                subject: nil,
                actorMemberId: actorMemberId
            )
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
            TodoDetailsEdit(
                familyId: familyId,
                todoId: todoId,
                title: title,
                memo: memo,
                window: nil,
                subject: nil,
                actorMemberId: actorMemberId
            )
        )
    }

    func updateCustomTodoDetails(_ edit: TodoDetailsEdit) async throws {
        try validateActorMemberId(edit.actorMemberId)
        let todoRef = db.collection("family").document(edit.familyId)
            .collection("todos").document(edit.todoId)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                db.runTransaction(
                    Self.makeTodoDetailsTransactionBlock(todoRef: todoRef, edit: edit),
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

    /// SR-072/SR-074 (Q-01): the stored document decides what counts as a change, so an edit from
    /// a stale form is checked against the window it would replace (`DateSelection.refusesWindow`).
    nonisolated static func refusesPastWindow(_ window: TodoDetailsWindow?, stored: [String: Any]) -> Bool {
        guard let window else { return false }
        return DateSelection.refusesWindow(
            DateSelection.WindowKey(start: window.start, end: window.end, precision: window.precision.rawValue),
            stored: DateSelection.WindowKey(
                start: stored["window_start"] as? String,
                end: stored["window_end"] as? String,
                precision: stored["precision"] as? String
            ),
            today: window.today
        )
    }

    nonisolated static func makeTodoDetailsTransactionBlock(
        todoRef: DocumentReference,
        edit: TodoDetailsEdit
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [todoRef, edit] transaction, errorPointer in
            do {
                guard let stored = try transaction.getDocument(todoRef).data() else {
                    throw TodoClientLifecycleTransactionError.notFound
                }
                if refusesPastWindow(edit.window, stored: stored) {
                    throw TodoClientLifecycleTransactionError.windowEndsBeforeToday
                }
                transaction.updateData(
                    todoDetailsFields(
                        title: edit.title,
                        memo: edit.memo,
                        actorMemberId: edit.actorMemberId,
                        window: edit.window,
                        subject: edit.subject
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
