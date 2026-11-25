import Foundation
import FirebaseFirestore

/// Archive, restore and status transition are plain field writes. Cloud Functions only own the
/// fuzzy window computation, so these three mutations run as rules-guarded client transactions
/// that write the exact field set `functions/src/todo-lifecycle.js` writes for the same inputs.
enum TodoClientLifecycleTarget: Equatable, Sendable {
    case archive
    case restore
    case transition(TodoStatus)
}

struct TodoClientLifecycleRequest: Equatable, Sendable {
    let todoId: String
    let actorMemberId: String
    let target: TodoClientLifecycleTarget
    let occurredOn: String?
}

@MainActor
extension TodoRepository {
    /// Returns nil for operation types that still belong to the server callable path.
    func clientLifecycleMutation(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationResult? {
        guard let request = Self.clientLifecycleRequest(operation) else { return nil }
        return try await runClientLifecycleMutation(request, familyId: familyId)
    }

    nonisolated static func clientLifecycleRequest(
        _ operation: TodoMutationOperation
    ) -> TodoClientLifecycleRequest? {
        switch operation.payload {
        case .archiveTodo(let value), .softDeleteTodo(let value):
            // Delete and archive are the same server operation today: the callable answered both
            // through the `archiveTodo` endpoint and wrote `deleted_at: null`, so the client
            // writes the identical field set for either label.
            return TodoClientLifecycleRequest(
                todoId: value.todoId,
                actorMemberId: value.actorMemberId,
                target: .archive,
                occurredOn: nil
            )
        case .restoreTodo(let value), .undoDeleteTodo(let value):
            return TodoClientLifecycleRequest(
                todoId: value.todoId,
                actorMemberId: value.actorMemberId,
                target: .restore,
                occurredOn: nil
            )
        case .statusTransition(let value):
            return TodoClientLifecycleRequest(
                todoId: value.todoId,
                actorMemberId: value.actorMemberId,
                target: .transition(value.to),
                occurredOn: value.occurredOn
            )
        default:
            return nil
        }
    }

    private func runClientLifecycleMutation(
        _ request: TodoClientLifecycleRequest,
        familyId: String
    ) async throws -> TodoMutationResult {
        let todoRef = db.collection("family").document(familyId)
            .collection("todos").document(request.todoId)
        let now = Date()
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                db.runTransaction(
                    Self.makeClientLifecycleTransactionBlock(
                        todoRef: todoRef,
                        request: request,
                        now: now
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
            throw Self.clientLifecycleError(error, target: request.target)
        }
        // Last write wins; the rules state gates make a second write a denied no-op.
        return TodoMutationResult(updatedAt: now, activityId: nil, acknowledgedAt: now)
    }

    nonisolated static func makeClientLifecycleTransactionBlock(
        todoRef: DocumentReference,
        request: TodoClientLifecycleRequest,
        now: Date
    ) -> (Transaction, NSErrorPointer) -> sending Any? {
        { [todoRef, request, now] transaction, errorPointer in
            do {
                let snapshot = try transaction.getDocument(todoRef)
                guard let todoData = snapshot.data() else {
                    throw TodoClientLifecycleTransactionError.notFound
                }
                let fields = try clientLifecycleFields(
                    request: request,
                    todoData: todoData,
                    now: now,
                    restoreAnchors: request.target == .restore
                        ? try restoreAnchorDocuments(transaction, todoRef: todoRef, todoData: todoData)
                        : nil
                )
                transaction.updateData(fields, forDocument: todoRef)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }

    /// SR-095: a restore reads the anchor owner and subscription in the same transaction, as the server does.
    nonisolated private static func restoreAnchorDocuments(
        _ transaction: Transaction,
        todoRef: DocumentReference,
        todoData: [String: Any]
    ) throws -> TodoRestoreAnchorDocuments? {
        guard let ids = TodoRestoreWindow.anchorDocumentIds(todoId: todoRef.documentID, todoData: todoData),
              let familyRef = todoRef.parent.parent else { return nil }
        let member = try transaction.getDocument(familyRef.collection("members").document(ids.memberId)).data()
        let subscription = try ids.subscriptionId.flatMap {
            try transaction.getDocument(familyRef.collection("guideSubscriptions").document($0)).data()
        }
        return TodoRestoreAnchorDocuments(member: member, subscription: subscription)
    }

    /// The behaviour oracle is `archiveTodo`, `restoreTodo` and `transitionTodoStatus` in
    /// `functions/src/todo-lifecycle.js`; this builder mirrors their field sets exactly.
    nonisolated static func clientLifecycleFields(
        request: TodoClientLifecycleRequest,
        todoData: [String: Any],
        now: Date,
        archiveRetention: TimeInterval = 30 * 24 * 60 * 60,
        restoreAnchors: TodoRestoreAnchorDocuments? = nil
    ) throws -> [String: Any] {
        switch request.target {
        case .archive:
            return try archiveFields(request: request, todoData: todoData, now: now, retention: archiveRetention)
        case .restore:
            return try restoreFields(request: request, todoData: todoData, anchors: restoreAnchors)
        case .transition(let targetStatus):
            return try transitionFields(request: request, todoData: todoData, targetStatus: targetStatus)
        }
    }

    nonisolated private static func archiveFields(
        request: TodoClientLifecycleRequest,
        todoData: [String: Any],
        now: Date,
        retention: TimeInterval
    ) throws -> [String: Any] {
        guard let status = todoData["status"] as? String,
              TodoStatus(rawValue: status) == .pending
                || TodoStatus(rawValue: status) == .done
                || TodoStatus(rawValue: status) == .skipped else {
            throw TodoClientLifecycleTransactionError.invalidArchiveTransition
        }
        let completedAt = todoData["completed_at"] ?? NSNull()
        let completedBy = todoData["completed_by"] ?? NSNull()
        let provenance: Any = status == TodoStatus.done.rawValue
            ? [
                "status": TodoStatus.done.rawValue,
                "completed_at": completedAt,
                "completed_by": completedBy
            ]
            : NSNull()
        // Rules accept 29..31 days around request.time + 30d; a device clock skewed beyond
        // that band is denied and surfaces as permissionDenied rather than retried.
        let fields: [String: Any] = [
            "status": TodoStatus.archived.rawValue,
            "archived_at": FieldValue.serverTimestamp(),
            "archived_by": request.actorMemberId,
            "deleted_at": NSNull(),
            "completed_at": NSNull(),
            "completed_by": NSNull(),
            "completion_provenance": provenance,
            "pending_purge_at": Timestamp(date: now.addingTimeInterval(retention)),
            "previous_status": status,
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": request.actorMemberId
        ]
        return fields.merging(clearedCascadeMark(todoData)) { lifecycle, _ in lifecycle }
    }

    /// LC-PROV (#103, owner 2026-11-24): a hand archive or restore clears the member-cascade mark, so a member restore
    /// brings back only the Todos its own cascade archived. As in `todo-lifecycle.js`, the key is written only when the
    /// Todo has a mark; the rules let a client write it only to clear it.
    nonisolated private static func clearedCascadeMark(_ todoData: [String: Any]) -> [String: Any] {
        guard let mark = todoData["member_archive_provenance"], !(mark is NSNull) else { return [:] }
        return ["member_archive_provenance": NSNull()]
    }

    nonisolated private static func restoreFields(
        request: TodoClientLifecycleRequest,
        todoData: [String: Any],
        anchors: TodoRestoreAnchorDocuments?
    ) throws -> [String: Any] {
        guard todoData["status"] as? String == TodoStatus.archived.rawValue,
              let previousRaw = todoData["previous_status"] as? String,
              let previousStatus = TodoStatus(rawValue: previousRaw),
              previousStatus != .archived else {
            throw TodoClientLifecycleTransactionError.invalidRestoreTransition
        }
        let provenance = todoData["completion_provenance"] as? [String: Any]
        let restoredCompletion = provenance?["status"] as? String == TodoStatus.done.rawValue
            ? (
                provenance?["completed_at"] ?? NSNull(),
                provenance?["completed_by"] ?? NSNull()
            )
            : (NSNull(), NSNull())
        let windowFields = TodoRestoreWindow.fields(todoId: request.todoId, todoData: todoData, anchors: anchors)
        return windowFields.merging([
            "status": previousStatus.rawValue,
            "previous_status": NSNull(),
            "pending_purge_at": NSNull(),
            "completed_at": restoredCompletion.0,
            "completed_by": restoredCompletion.1,
            "completion_provenance": NSNull(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": request.actorMemberId
        ].merging(clearedCascadeMark(todoData)) { lifecycle, _ in lifecycle }) { _, lifecycle in lifecycle }
    }

    nonisolated private static func transitionFields(
        request: TodoClientLifecycleRequest,
        todoData: [String: Any],
        targetStatus: TodoStatus
    ) throws -> [String: Any] {
        guard let currentRaw = todoData["status"] as? String,
              let currentStatus = TodoStatus(rawValue: currentRaw) else {
            throw TodoClientLifecycleTransactionError.malformedTodo
        }
        switch (currentStatus, targetStatus) {
        case (.pending, .done):
            if let occurredOn = request.occurredOn, !CivilDatePolicy.isCanonical(occurredOn) {
                throw TodoClientLifecycleTransactionError.invalidOccurredOn
            }
            return [
                "status": TodoStatus.done.rawValue,
                "completed_at": FieldValue.serverTimestamp(),
                "completed_by": request.actorMemberId,
                "occurred_on": request.occurredOn.map { $0 as Any } ?? NSNull(),
                "updated_at": FieldValue.serverTimestamp(),
                "updated_by": request.actorMemberId
            ]
        case (.done, .pending):
            return [
                "status": TodoStatus.pending.rawValue,
                "completed_at": NSNull(),
                "completed_by": NSNull(),
                "occurred_on": NSNull(),
                "updated_at": FieldValue.serverTimestamp(),
                "updated_by": request.actorMemberId
            ]
        default:
            throw TodoClientLifecycleTransactionError.invalidStatusTransition
        }
    }
}
