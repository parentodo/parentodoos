import Foundation
@preconcurrency import FirebaseFirestore

enum TodoRepositoryTransactionError: LocalizedError, Equatable {
    case missingAffectedTodo(String)
    case targetNotInTransactionScope(String)
    case retryExhausted(String)
    case conflictingUpdatedAt(String)

    var errorDescription: String? {
        switch self {
        case .missingAffectedTodo(let todoId):
            return "Unable to save the chain shift because Todo \(todoId) changed or no longer exists."
        case .targetNotInTransactionScope:
            return "Unable to save the chain shift because the selected Todo changed or no longer exists."
        case .retryExhausted:
            return "Unable to save the chain shift because the schedule changed at the same time. Please try again."
        case .conflictingUpdatedAt:
            return "Unable to save the chain shift because the schedule changed at the same time. Please try again."
        }
    }
}

enum TodoRepositoryChainShiftFailureInjection: Sendable {
    case afterTodoUpdatesBeforeActivity
    case retryExhaustedBeforeCommit
}

private final class TodoChainShiftTransactionResult: NSObject {
    let changed: [Todo]

    init(changed: [Todo]) {
        self.changed = changed
    }
}

private struct TodoChainShiftTransactionContext {
    let transactionTodoIds: [String]
    let todoRefs: [DocumentReference]
    let targetTodoId: String
    let offset: DateComponents
    let today: String
    let todosCollection: CollectionReference
    let actorMemberId: String
    let activitiesCollection: CollectionReference
    let failureInjection: TodoRepositoryChainShiftFailureInjection?
    let expectedUpdatedAtByTodoId: [String: Date]
}

private enum TodoChainShiftConflictMarker {
    static let domain = "TodoRepositoryChainShiftConflict"
    static let todoIdKey = "todo_id"
}

extension TodoRepository {
    func shiftTodosWithChainTransaction(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        today: String,
        expectedUpdatedAtByTodoId: [String: Date] = [:]
    ) async throws -> [Todo] {
        try validateActorMemberId(actorMemberId)
        try ScheduleShiftService.validateShiftOffset(offset)
        markMutationPersistenceStartedForTesting()

        let transactionTodoIds = normalizedTransactionTodoIds(affectedTodoIds, targetTodoId: targetTodoId)
        let familyRef = db.collection("family").document(familyId)
        let todosCollection = familyRef.collection("todos")
        let activitiesCollection = familyRef.collection("activities")
        let todoRefs = transactionTodoIds.map { todosCollection.document($0) }
        let failureInjection = chainShiftFailureInjection

        do {
            let context = TodoChainShiftTransactionContext(
                transactionTodoIds: transactionTodoIds,
                todoRefs: todoRefs,
                targetTodoId: targetTodoId,
                offset: offset,
                today: today,
                todosCollection: todosCollection,
                actorMemberId: actorMemberId,
                activitiesCollection: activitiesCollection,
                failureInjection: failureInjection,
                expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
            )
            nonisolated(unsafe) let transactionBlock = Self.makeChainShiftTransactionBlock(context)
            let result = try await db.runTransaction(transactionBlock)
            return (result as? TodoChainShiftTransactionResult)?.changed ?? []
        } catch let error as NSError where isChainShiftConflictError(error) {
            try await recordChainShiftConflictActivity(
                activitiesCollection: activitiesCollection,
                actorMemberId: actorMemberId,
                targetTodoIds: transactionTodoIds
            )
            throw TodoRepositoryTransactionError.conflictingUpdatedAt(
                error.userInfo[TodoChainShiftConflictMarker.todoIdKey] as? String ?? targetTodoId
            )
        } catch let error as NSError where isRetryExhaustedTransactionError(error) {
            throw TodoRepositoryTransactionError.retryExhausted(error.localizedDescription)
        }
    }

    nonisolated private static func makeChainShiftTransactionBlock(
        _ context: TodoChainShiftTransactionContext
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer -> Any? in
            do {
                let latestTodos = try zip(context.transactionTodoIds, context.todoRefs).map { todoId, todoRef -> Todo in
                    let snapshot = try transaction.getDocument(todoRef)
                    guard snapshot.exists,
                          let data = snapshot.data(),
                          let todo = TodoRepository.todoFromTransactionData(id: todoId, data: data) else {
                        throw TodoRepositoryTransactionError.missingAffectedTodo(todoId)
                    }
                    return todo
                }

                guard let latestTarget = latestTodos.first(where: { $0.id == context.targetTodoId }) else {
                    throw TodoRepositoryTransactionError.targetNotInTransactionScope(context.targetTodoId)
                }

                try TodoRepository.validateChainShiftUpdatedAtPreconditionsForTransaction(
                    latestTodos,
                    expectedUpdatedAtByTodoId: context.expectedUpdatedAtByTodoId
                )

                let changed = try ScheduleShiftService.shiftWithChain(
                    target: latestTarget,
                    allTodos: latestTodos,
                    offset: context.offset,
                    today: context.today
                )
                guard !changed.isEmpty else { return TodoChainShiftTransactionResult(changed: []) }

                let beforeById = Dictionary(uniqueKeysWithValues: latestTodos.map { ($0.id, $0) })
                let changedWithAudit = changed.map {
                    TodoRepository.todoWithAuditForTransaction($0, updatedBy: context.actorMemberId)
                }
                for todo in changed {
                    transaction.updateData(
                        TodoRepository.chainShiftFieldsForTransaction(for: todo, actorMemberId: context.actorMemberId),
                        forDocument: context.todosCollection.document(todo.id)
                    )
                }

                try TodoRepository.throwInjectedChainShiftFailureIfNeededForTransaction(context.failureInjection)

                transaction.setData(
                    TodoRepository.chainShiftActivityDataForTransaction(
                        actorMemberId: context.actorMemberId,
                        before: changed.compactMap { beforeById[$0.id] },
                        after: changedWithAudit
                    ),
                    forDocument: context.activitiesCollection.document()
                )
                return TodoChainShiftTransactionResult(changed: changedWithAudit)
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    nonisolated private func normalizedTransactionTodoIds(_ todoIds: [String], targetTodoId: String) -> [String] {
        Array(Set(todoIds + [targetTodoId])).sorted()
    }

    nonisolated func chainShiftFields(for todo: Todo, actorMemberId: String) -> [String: Any] {
        Self.chainShiftFieldsForTransaction(for: todo, actorMemberId: actorMemberId)
    }

    nonisolated static func chainShiftFieldsForTransaction(for todo: Todo, actorMemberId: String) -> [String: Any] {
        [
            "window_start": todo.windowStart,
            "window_end": todo.windowEnd,
            "sort_order": todo.sortOrder,
            "shift_intent": encodeShiftIntentForTransaction(todo.shiftIntent ?? .none),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId
        ]
    }

    nonisolated static func todoWithAuditForTransaction(_ todo: Todo, updatedBy: String) -> Todo {
        var audited = todo
        audited.updatedBy = updatedBy
        return audited
    }

    nonisolated func chainShiftActivityData(
        actorMemberId: String,
        before: [Todo],
        after: [Todo]
    ) -> [String: Any] {
        Self.chainShiftActivityDataForTransaction(
            actorMemberId: actorMemberId,
            before: before,
            after: after
        )
    }

    nonisolated static func chainShiftActivityDataForTransaction(
        actorMemberId: String,
        before: [Todo],
        after: [Todo]
    ) -> [String: Any] {
        activityDataForTransaction(
            action: .todoShifted,
            actorMemberId: actorMemberId,
            before: before,
            after: after
        )
    }

    nonisolated static func chainShiftConflictActivityDataForTransaction(
        actorMemberId: String,
        targetTodoIds: [String]
    ) -> [String: Any] {
        [
            "created_by": actorMemberId,
            "action": TodoActivityAction.chainShiftConflict.rawValue,
            "target_todo_ids": Array(Set(targetTodoIds)).sorted(),
            "before_snapshot": [],
            "after_snapshot": [],
            "created_at": FieldValue.serverTimestamp(),
            "previous_status": NSNull()
        ]
    }

    nonisolated static func validateChainShiftUpdatedAtPreconditionsForTransaction(
        _ latestTodos: [Todo],
        expectedUpdatedAtByTodoId: [String: Date]
    ) throws {
        guard !expectedUpdatedAtByTodoId.isEmpty else { return }
        for todo in latestTodos {
            guard let expected = expectedUpdatedAtByTodoId[todo.id],
                  let actual = todo.updatedAt else { continue }
            if actual != expected {
                throw NSError(
                    domain: TodoChainShiftConflictMarker.domain,
                    code: 1,
                    userInfo: [
                        TodoChainShiftConflictMarker.todoIdKey: todo.id,
                        NSLocalizedDescriptionKey: "Todo \(todo.id) changed during chain shift."
                    ]
                )
            }
        }
    }

    nonisolated private func isRetryExhaustedTransactionError(_ error: NSError) -> Bool {
        error.domain == FirestoreErrorDomain && error.code == 10
    }

    nonisolated private func isChainShiftConflictError(_ error: NSError) -> Bool {
        error.domain == TodoChainShiftConflictMarker.domain
    }

    private func recordChainShiftConflictActivity(
        activitiesCollection: CollectionReference,
        actorMemberId: String,
        targetTodoIds: [String]
    ) async throws {
        try await activitiesCollection.document().setData(
            Self.chainShiftConflictActivityDataForTransaction(
                actorMemberId: actorMemberId,
                targetTodoIds: targetTodoIds
            )
        )
    }

    nonisolated static func throwInjectedChainShiftFailureIfNeededForTransaction(
        _ failureInjection: TodoRepositoryChainShiftFailureInjection?
    ) throws {
        switch failureInjection {
        case .afterTodoUpdatesBeforeActivity:
            throw NSError(
                domain: "TodoRepositoryChainShiftFailureInjection",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Injected chain-shift transaction failure."]
            )
        case .retryExhaustedBeforeCommit:
            throw NSError(
                domain: FirestoreErrorDomain,
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "Injected chain-shift retry exhaustion."]
            )
        case nil:
            return
        }
    }
}
