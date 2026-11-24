import Foundation

private enum TodoLifecycleError: Error, Equatable, LocalizedError {
    case invalidTransition(from: TodoStatus, action: TodoLifecycleAction)
    case missingPreviousStatus(action: TodoLifecycleAction)
    case missingDeletedAt(action: TodoLifecycleAction)
    case missingPendingPurgeAt(action: TodoLifecycleAction)
    case missingActorMemberId
    case protectedArchivedMemberTodo
    case purgeWindowNotElapsed

    var errorDescription: String? {
        switch self {
        case .invalidTransition:
            return ErrorText.lifecycleTransitionInvalid
        case .missingPreviousStatus:
            return ErrorText.previousStatusMissing
        case .missingDeletedAt:
            return ErrorText.deletedAtMissing
        case .missingPendingPurgeAt:
            return ErrorText.purgeDeadlineMissing
        case .missingActorMemberId:
            return ErrorText.actorMemberMissing
        case .protectedArchivedMemberTodo:
            return ErrorText.archivedMemberTodoProtected
        case .purgeWindowNotElapsed:
            return ErrorText.permanentDeleteUndoWindow
        }
    }
}

// MARK: - Lifecycle transitions

extension TodoStatusTransitionService {
    func archive(todo: Todo, actorMemberId: String, now: Date) throws -> TodoLifecycleTransition {
        try validateTodoLifecycleActor(actorMemberId)
        guard todo.status.isActive || todo.status == .done || todo.status == .skipped else {
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .archive)
        }
        return TodoLifecycleTransitionFactory.archive(
            todo: todo,
            actorMemberId: actorMemberId,
            now: now,
            archiveRetention: archiveRetention
        )
    }

    /// `anchor`: the Todo's current anchor, from which a pending restore recomputes the window (SR-095).
    func restore(
        todo: Todo,
        actorMemberId: String,
        now: Date,
        archivedMemberProtected: Bool = false,
        anchor: Date? = nil
    ) throws -> TodoLifecycleTransition {
        try validateTodoLifecycleActor(actorMemberId)
        try validateArchivedMemberProtection(archivedMemberProtected)
        guard todo.status == .archived else {
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .restore)
        }
        guard let previousStatus = todo.previousStatus, !previousStatus.isRemoved else {
            throw TodoLifecycleError.missingPreviousStatus(action: .restore)
        }
        return TodoLifecycleTransitionFactory.restore(
            todo: todo,
            previousStatus: previousStatus,
            actorMemberId: actorMemberId,
            now: now,
            anchor: anchor
        )
    }
}

extension TodoStatusTransitionService {
    func softDelete(
        todo: Todo,
        actorMemberId: String,
        now: Date,
        archivedMemberProtected: Bool = false
    ) throws -> TodoLifecycleTransition {
        try validateTodoLifecycleActor(actorMemberId)
        try validateArchivedMemberProtection(archivedMemberProtected)
        guard todo.status != .archived else {
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .softDelete)
        }
        return TodoLifecycleTransitionFactory.softDelete(
            todo: todo,
            actorMemberId: actorMemberId,
            now: now,
            archiveRetention: archiveRetention
        )
    }

    func undoDelete(
        todo: Todo,
        actorMemberId: String,
        now: Date,
        archivedMemberProtected: Bool = false,
        anchor: Date? = nil
    ) throws -> TodoLifecycleTransition {
        try validateTodoLifecycleActor(actorMemberId)
        try validateArchivedMemberProtection(archivedMemberProtected)
        guard todo.status == .archived else {
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .undoDelete)
        }
        guard todo.pendingPurgeAt != nil else {
            throw TodoLifecycleError.missingPendingPurgeAt(action: .undoDelete)
        }
        guard let previousStatus = todo.previousStatus, !previousStatus.isRemoved else {
            throw TodoLifecycleError.missingPreviousStatus(action: .undoDelete)
        }
        return TodoLifecycleTransitionFactory.undoDelete(
            todo: todo,
            previousStatus: previousStatus,
            actorMemberId: actorMemberId,
            now: now,
            anchor: anchor
        )
    }
}

// MARK: - Purge eligibility

extension TodoStatusTransitionService {
    func isPurgeEligible(todo: Todo, now: Date, archivedMemberProtected: Bool) throws -> Bool {
        if let blocker = todoPurgeBlockerError(
            todo: todo,
            archivedMemberProtected: archivedMemberProtected
        ) {
            throw blocker
        }
        guard let pendingPurgeAt = todo.pendingPurgeAt else {
            throw TodoLifecycleError.missingPendingPurgeAt(action: .purge)
        }
        guard pendingPurgeAt <= now else {
            throw TodoLifecycleError.purgeWindowNotElapsed
        }
        return true
    }

    func purgeConfirmationState(
        todo: Todo,
        now: Date,
        archivedMemberProtected: Bool
    ) -> TodoPurgeConfirmationState {
        if let blocker = todoPurgeBlockerMessage(
            todo: todo,
            archivedMemberProtected: archivedMemberProtected
        ) {
            return .unavailable(blocker)
        }
        guard let pendingPurgeAt = todo.pendingPurgeAt else { return .requiresConfirmation }
        guard pendingPurgeAt <= now else {
            return .requiresUndoWindow(pendingPurgeAt)
        }
        return .requiresConfirmation
    }
}

private func validateTodoLifecycleActor(_ actorMemberId: String) throws {
    if actorMemberId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        throw TodoLifecycleError.missingActorMemberId
    }
}

private func validateArchivedMemberProtection(_ archivedMemberProtected: Bool) throws {
    if archivedMemberProtected {
        throw TodoLifecycleError.protectedArchivedMemberTodo
    }
}

private func todoPurgeBlockerMessage(todo: Todo, archivedMemberProtected: Bool) -> String? {
    if todo.status != .archived {
        return ErrorText.permanentDeleteNeedsArchived
    }
    if archivedMemberProtected {
        return TodoLifecycleError.protectedArchivedMemberTodo.localizedDescription
    }
    if todo.pendingPurgeAt == nil {
        return TodoLifecycleError.missingPendingPurgeAt(action: .purge).localizedDescription
    }
    if todo.previousStatus?.isRemoved != false {
        return TodoLifecycleError.missingPreviousStatus(action: .undoDelete).localizedDescription
    }
    return nil
}

private func todoPurgeBlockerError(
    todo: Todo,
    archivedMemberProtected: Bool
) -> TodoLifecycleError? {
    if todo.status != .archived {
        return .invalidTransition(from: todo.status, action: .purge)
    }
    if archivedMemberProtected {
        return .protectedArchivedMemberTodo
    }
    if todo.pendingPurgeAt == nil {
        return .missingPendingPurgeAt(action: .purge)
    }
    if todo.previousStatus?.isRemoved != false {
        return .missingPreviousStatus(action: .undoDelete)
    }
    return nil
}
