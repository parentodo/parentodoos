import Foundation
@preconcurrency import FirebaseFirestore

extension TodoRepository {
    /// Soft-delete a todo into the undo window before purge eligibility.
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await applyLifecycleTransition(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            action: .softDelete
        )
    }

    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await applyLifecycleTransition(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            action: .archive
        )
    }

    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await applyLifecycleTransition(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            action: .restore
        )
    }

    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await applyLifecycleTransition(
            familyId: familyId,
            todoId: todoId,
            actorMemberId: actorMemberId,
            action: .undoDelete
        )
    }

    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try validateActorMemberId(actorMemberId)

        let ref = db.collection("family").document(familyId)
            .collection("todos").document(todoId)
        nonisolated(unsafe) let transactionBlock = Self.makePermanentDeleteTransactionBlock(ref: ref, todoId: todoId)
        _ = try await db.runTransaction(transactionBlock)
        markMutationPersistenceStartedForTesting()
    }

    private func applyLifecycleTransition(
        familyId: String,
        todoId: String,
        actorMemberId: String,
        action: TodoLifecycleAction
        ) async throws {
        try validateActorMemberId(actorMemberId)
        markMutationPersistenceStartedForTesting()

        let ref = db.collection("family").document(familyId)
            .collection("todos").document(todoId)
        nonisolated(unsafe) let transactionBlock = Self.makeLifecycleTransitionTransactionBlock(
            ref: ref,
            todoId: todoId,
            action: action,
            actorMemberId: actorMemberId
        )
        _ = try await db.runTransaction(transactionBlock)
    }

    nonisolated private static func makePermanentDeleteTransactionBlock(
        ref: DocumentReference,
        todoId: String
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer -> Any? in
            do {
                let snapshot = try transaction.getDocument(ref)
                guard snapshot.exists,
                      let data = snapshot.data(),
                      let todo = TodoRepository.todoFromTransactionData(id: todoId, data: data) else {
                    throw TodoRepositoryTransactionError.missingAffectedTodo(todoId)
                }
                let isEligible = try TodoStatusTransitionService().isPurgeEligible(
                    todo: todo,
                    now: Date(),
                    archivedMemberProtected: false
                )
                guard isEligible else {
                    throw TodoLifecycleError.purgeWindowNotElapsed
                }
                transaction.deleteDocument(ref)
                return nil
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    nonisolated private static func makeLifecycleTransitionTransactionBlock(
        ref: DocumentReference,
        todoId: String,
        action: TodoLifecycleAction,
        actorMemberId: String
    ) -> (Transaction, NSErrorPointer) -> Any? {
        { transaction, errorPointer -> Any? in
            do {
                let snapshot = try transaction.getDocument(ref)
                guard snapshot.exists,
                      let data = snapshot.data(),
                      let todo = TodoRepository.todoFromTransactionData(id: todoId, data: data) else {
                    throw TodoRepositoryTransactionError.missingAffectedTodo(todoId)
                }
                let transition = try TodoRepository.lifecycleTransitionForTransaction(
                    action: action,
                    todo: todo,
                    actorMemberId: actorMemberId,
                    now: Date()
                )
                transaction.updateData(transition.fields, forDocument: ref)
                return nil
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }
    }

    nonisolated private static func lifecycleTransitionForTransaction(
        action: TodoLifecycleAction,
        todo: Todo,
        actorMemberId: String,
        now: Date
    ) throws -> TodoLifecycleTransition {
        let service = TodoStatusTransitionService()
        switch action {
        case .archive:
            return try service.archive(todo: todo, actorMemberId: actorMemberId, now: now)
        case .restore:
            return try service.restore(todo: todo, actorMemberId: actorMemberId, now: now)
        case .softDelete:
            return try service.softDelete(todo: todo, actorMemberId: actorMemberId, now: now)
        case .undoDelete:
            return try service.undoDelete(todo: todo, actorMemberId: actorMemberId, now: now)
        case .purge:
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .purge)
        }
    }
}
