import Foundation
@preconcurrency import FirebaseFirestore

extension TodoRepository {
    nonisolated static func makeStatusToggleTransactionBlock(
        ref: DocumentReference,
        todoId: String,
        updates: [String: Any],
        newStatus: TodoStatus,
        actorMemberId: String,
        activitiesCollection: CollectionReference
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer -> Any? in
            do {
                let snapshot = try transaction.getDocument(ref)
                guard snapshot.exists,
                      let data = snapshot.data(),
                      let before = Self.todoFromTransactionData(id: todoId, data: data) else {
                    throw TodoRepositoryTransactionError.missingAffectedTodo(todoId)
                }
                let after = Self.todoByApplyingFirestoreFieldsForTransaction(updates, to: before)
                let action: TodoActivityAction = newStatus == .done ? .todoCompleted : .todoUncompleted
                transaction.updateData(updates, forDocument: ref)
                transaction.setData(
                    Self.activityDataForTransaction(
                        action: action,
                        actorMemberId: actorMemberId,
                        before: [before],
                        after: [after]
                    ),
                    forDocument: activitiesCollection.document()
                )
                return nil
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    nonisolated static func makeBatchUpdateTransactionBlock(
        updates: [(todoId: String, fields: [String: Any])],
        todosCollection: CollectionReference,
        actorMemberId: String,
        activitiesCollection: CollectionReference
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer -> Any? in
            do {
                let preparedUpdates = try updates.map { update -> TodoRepositoryPreparedActivityUpdate in
                    let ref = todosCollection.document(update.todoId)
                    let snapshot = try transaction.getDocument(ref)
                    guard snapshot.exists,
                          let data = snapshot.data(),
                          let before = Self.todoFromTransactionData(id: update.todoId, data: data) else {
                        throw TodoRepositoryTransactionError.missingAffectedTodo(update.todoId)
                    }

                    let fields = Self.normalizedBatchUpdateFieldsForTransaction(
                        update.fields,
                        actorMemberId: actorMemberId
                    )

                    let after = Self.todoByApplyingFirestoreFieldsForTransaction(fields, to: before)
                    try TodoUpdateMutationValidator.validateMaterializedTodo(after)
                    return TodoRepositoryPreparedActivityUpdate(
                        ref: ref,
                        before: before,
                        fields: fields,
                        after: after
                    )
                }

                for update in preparedUpdates {
                    transaction.updateData(update.fields, forDocument: update.ref)
                }

                let beforeTodos = preparedUpdates.map { $0.before }
                let afterTodos = preparedUpdates.map { $0.after }
                let normalizedFields = preparedUpdates.map { $0.fields }

                if !afterTodos.isEmpty {
                    transaction.setData(
                        Self.activityDataForTransaction(
                            action: Self.activityActionForTransaction(
                                before: beforeTodos,
                                after: afterTodos,
                                fields: normalizedFields
                            ),
                            actorMemberId: actorMemberId,
                            before: beforeTodos,
                            after: afterTodos
                        ),
                        forDocument: activitiesCollection.document()
                    )
                }
                return nil
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }
}
