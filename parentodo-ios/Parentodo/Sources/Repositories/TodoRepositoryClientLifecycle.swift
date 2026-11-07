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
    let expectedUpdatedAt: Date
    let target: TodoClientLifecycleTarget
    let occurredOn: String?
}

/// Bridged into the transaction's `NSErrorPointer`, so both the failure kind and the message
/// survive the Firestore transaction queue.
enum TodoClientLifecycleTransactionError: Error, CustomNSError, Equatable {
    case stale
    case notFound
    case invalidArchiveTransition
    case invalidRestoreTransition
    case invalidStatusTransition
    case invalidOccurredOn
    case malformedTodo

    static var errorDomain: String { "TodoClientLifecycleTransaction" }

    var errorCode: Int {
        switch self {
        case .stale: 1
        case .notFound: 2
        case .invalidArchiveTransition: 3
        case .invalidRestoreTransition: 4
        case .invalidStatusTransition: 5
        case .invalidOccurredOn: 6
        case .malformedTodo: 7
        }
    }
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
        case .archiveTodo(let value):
            return TodoClientLifecycleRequest(
                todoId: value.todoId,
                actorMemberId: value.actorMemberId,
                expectedUpdatedAt: value.expectedUpdatedAt,
                target: .archive,
                occurredOn: nil
            )
        case .restoreTodo(let value):
            return TodoClientLifecycleRequest(
                todoId: value.todoId,
                actorMemberId: value.actorMemberId,
                expectedUpdatedAt: value.expectedUpdatedAt,
                target: .restore,
                occurredOn: nil
            )
        case .statusTransition(let value):
            return TodoClientLifecycleRequest(
                todoId: value.todoId,
                actorMemberId: value.actorMemberId,
                expectedUpdatedAt: value.expectedUpdatedAt,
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
                guard let updatedAt = todoData["updated_at"] as? Timestamp,
                      TodoMutationTimestampRepository.revisionDate(updatedAt)
                        == request.expectedUpdatedAt else {
                    throw TodoClientLifecycleTransactionError.stale
                }
                let fields = try clientLifecycleFields(
                    request: request,
                    todoData: todoData,
                    now: now
                )
                transaction.updateData(fields, forDocument: todoRef)
            } catch {
                errorPointer?.pointee = error as NSError
            }
            return nil
        }
    }

    /// The behaviour oracle is `archiveTodo`, `restoreTodo` and `transitionTodoStatus` in
    /// `functions/src/todo-lifecycle.js`; this builder mirrors their field sets exactly.
    nonisolated static func clientLifecycleFields(
        request: TodoClientLifecycleRequest,
        todoData: [String: Any],
        now: Date,
        archiveRetention: TimeInterval = 30 * 24 * 60 * 60
    ) throws -> [String: Any] {
        switch request.target {
        case .archive:
            return try archiveFields(request: request, todoData: todoData, now: now, retention: archiveRetention)
        case .restore:
            return try restoreFields(request: request, todoData: todoData)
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
        return [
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
    }

    nonisolated private static func restoreFields(
        request: TodoClientLifecycleRequest,
        todoData: [String: Any]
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
        return [
            "status": previousStatus.rawValue,
            "previous_status": NSNull(),
            "pending_purge_at": NSNull(),
            "completed_at": restoredCompletion.0,
            "completed_by": restoredCompletion.1,
            "completion_provenance": NSNull(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": request.actorMemberId
        ]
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

    nonisolated static func clientLifecycleError(
        _ error: Error,
        target: TodoClientLifecycleTarget
    ) -> Error {
        if let lifecycleError = error as? TodoLifecycleAPIError { return lifecycleError }
        let nsError = error as NSError
        if nsError.domain == TodoClientLifecycleTransactionError.errorDomain {
            switch nsError.code {
            case TodoClientLifecycleTransactionError.stale.errorCode:
                return TodoLifecycleAPIError.stale
            case TodoClientLifecycleTransactionError.notFound.errorCode:
                // `transitionTodoStatus` maps todo_not_found to FAILED_PRECONDITION (stale),
                // while `lifecycleError` (archive/restore) maps it to NOT_FOUND.
                return target == .transition(.done) || target == .transition(.pending)
                    ? TodoLifecycleAPIError.stale
                    : TodoLifecycleAPIError.notFound
            case TodoClientLifecycleTransactionError.invalidOccurredOn.errorCode:
                return TodoLifecycleAPIError.invalidRequest("invalid_occurred_on")
            case TodoClientLifecycleTransactionError.malformedTodo.errorCode:
                return TodoLifecycleAPIError.schema("Malformed Todo document")
            default:
                // `lifecycleError` maps invalid transitions to FAILED_PRECONDITION, which the
                // callable error classifier surfaces as `.stale`.
                return TodoLifecycleAPIError.stale
            }
        }
        guard nsError.domain == FirestoreErrorDomain else {
            return TodoLifecycleAPIError.server(nsError.localizedDescription)
        }
        switch nsError.code {
        case 16:
            return TodoLifecycleAPIError.unauthenticated
        case 7:
            return TodoLifecycleAPIError.permissionDenied
        case 5:
            return TodoLifecycleAPIError.notFound
        case 9, 10:
            return TodoLifecycleAPIError.stale
        case 3:
            return TodoLifecycleAPIError.invalidRequest(nsError.localizedDescription)
        case 1, 4, 8, 14:
            return TodoLifecycleAPIError.network(nsError.localizedDescription)
        default:
            return TodoLifecycleAPIError.server(nsError.localizedDescription)
        }
    }
}
