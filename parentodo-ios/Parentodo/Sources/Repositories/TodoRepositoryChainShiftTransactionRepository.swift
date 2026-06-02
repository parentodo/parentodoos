import Foundation
@preconcurrency import FirebaseFirestore

enum TodoRepositoryTransactionError: LocalizedError, Equatable {
    case missingAffectedTodo(String)
    case targetNotInTransactionScope(String)
    case retryExhausted(String)

    var errorDescription: String? {
        switch self {
        case .missingAffectedTodo(let todoId):
            return "Unable to save the chain shift because Todo \(todoId) changed or no longer exists."
        case .targetNotInTransactionScope:
            return "Unable to save the chain shift because the selected Todo changed or no longer exists."
        case .retryExhausted:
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
}

extension TodoRepository {
    func shiftTodosWithChainTransaction(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        actorMemberId: String,
        today: String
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
                failureInjection: failureInjection
            )
            nonisolated(unsafe) let transactionBlock = Self.makeChainShiftTransactionBlock(context)
            let result = try await db.runTransaction(transactionBlock)
            return (result as? TodoChainShiftTransactionResult)?.changed ?? []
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
            action: .todoChainShift,
            actorMemberId: actorMemberId,
            before: before,
            after: after
        )
    }

    nonisolated private func isRetryExhaustedTransactionError(_ error: NSError) -> Bool {
        error.domain == FirestoreErrorDomain && error.code == 10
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
