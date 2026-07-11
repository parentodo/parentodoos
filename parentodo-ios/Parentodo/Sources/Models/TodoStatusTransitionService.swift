import Foundation

enum TodoLifecycleAction: Equatable {
    case archive
    case restore
    case softDelete
    case undoDelete
    case purge
}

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
            return "This Todo cannot be moved to the requested lifecycle state."
        case .missingPreviousStatus:
            return "This Todo cannot be restored because its previous status is missing."
        case .missingDeletedAt:
            return "This deleted Todo is missing its deletion timestamp."
        case .missingPendingPurgeAt:
            return "This archived Todo is missing its purge deadline."
        case .missingActorMemberId:
            return "Unable to save this Todo change because the active parent member is missing."
        case .protectedArchivedMemberTodo:
            return "This Todo must be retained while its archived member history is protected."
        case .purgeWindowNotElapsed:
            return "Permanent delete is available after the undo window ends."
        }
    }
}

enum TodoPurgeConfirmationState: Equatable {
    case unavailable(String)
    case requiresUndoWindow(Date)
    case requiresConfirmation
}

struct TodoLifecycleTransition: Equatable {
    let todo: Todo
    let fields: [String: Any]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.todo == rhs.todo
            && NSDictionary(dictionary: lhs.fields).isEqual(to: rhs.fields)
    }
}

struct TodoStatusTransitionService {
    let undoWindow: TimeInterval
    let archiveRetention: TimeInterval

    init(undoWindow: TimeInterval = 10, archiveRetention: TimeInterval = 30 * 24 * 60 * 60) {
        self.undoWindow = undoWindow
        self.archiveRetention = archiveRetention
    }

    func archive(todo: Todo, actorMemberId: String, now: Date) throws -> TodoLifecycleTransition {
        try validateActor(actorMemberId)
        guard todo.status.isActive || todo.status == .done || todo.status == .skipped else {
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .archive)
        }

        return transition(
            todo: todo,
            status: .archived,
            actorMemberId: actorMemberId,
            archivedAt: nil,
            archivedBy: nil,
            deletedAt: nil,
            pendingPurgeAt: now.addingTimeInterval(archiveRetention),
            previousStatus: recoverableStatus(from: todo),
            updatedAt: now,
            fields: [
                "status": TodoStatus.archived.rawValue,
                "completed_at": NSNull(),
                "completed_by": NSNull(),
                "archived_at": NSNull(),
                "archived_by": NSNull(),
                "deleted_at": NSNull(),
                "pending_purge_at": now.addingTimeInterval(archiveRetention),
                "previous_status": recoverableStatus(from: todo).rawValue
            ]
        )
    }

    func restore(
        todo: Todo,
        actorMemberId: String,
        now: Date,
        archivedMemberProtected: Bool = false
    ) throws -> TodoLifecycleTransition {
        try validateActor(actorMemberId)
        try validateArchivedMemberProtection(archivedMemberProtected)
        guard todo.status == .archived else {
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .restore)
        }
        guard let previousStatus = todo.previousStatus, !previousStatus.isRemoved else {
            throw TodoLifecycleError.missingPreviousStatus(action: .restore)
        }

        var restoreFields: [String: Any] = [
            "status": previousStatus.rawValue,
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull()
        ]
        applyCompletionFieldsIfNeeded(status: previousStatus, fields: &restoreFields, actorMemberId: actorMemberId, now: now)

        return transition(
            todo: todo,
            status: previousStatus,
            actorMemberId: actorMemberId,
            archivedAt: nil,
            archivedBy: nil,
            deletedAt: nil,
            pendingPurgeAt: nil,
            previousStatus: nil,
            updatedAt: now,
            fields: restoreFields
        )
    }

    func softDelete(
        todo: Todo,
        actorMemberId: String,
        now: Date,
        archivedMemberProtected: Bool = false
    ) throws -> TodoLifecycleTransition {
        try validateActor(actorMemberId)
        try validateArchivedMemberProtection(archivedMemberProtected)
        guard todo.status != .archived && todo.status != .deleted else {
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .softDelete)
        }
        let previousStatus = recoverableStatus(from: todo)
        let pendingPurgeAt = now.addingTimeInterval(archiveRetention)

        return transition(
            todo: todo,
            status: .archived,
            actorMemberId: actorMemberId,
            archivedAt: nil,
            archivedBy: nil,
            deletedAt: nil,
            pendingPurgeAt: pendingPurgeAt,
            previousStatus: previousStatus,
            updatedAt: now,
            fields: [
                "status": TodoStatus.archived.rawValue,
                "completed_at": NSNull(),
                "completed_by": NSNull(),
                "archived_at": NSNull(),
                "archived_by": NSNull(),
                "deleted_at": NSNull(),
                "pending_purge_at": pendingPurgeAt,
                "previous_status": previousStatus.rawValue
            ]
        )
    }

    func undoDelete(
        todo: Todo,
        actorMemberId: String,
        now: Date,
        archivedMemberProtected: Bool = false
    ) throws -> TodoLifecycleTransition {
        try validateActor(actorMemberId)
        try validateArchivedMemberProtection(archivedMemberProtected)
        guard todo.status == .archived || todo.status == .deleted else {
            throw TodoLifecycleError.invalidTransition(from: todo.status, action: .undoDelete)
        }
        guard todo.pendingPurgeAt != nil else {
            throw TodoLifecycleError.missingPendingPurgeAt(action: .undoDelete)
        }
        guard let previousStatus = todo.previousStatus, !previousStatus.isRemoved else {
            throw TodoLifecycleError.missingPreviousStatus(action: .undoDelete)
        }

        var undoFields: [String: Any] = [
            "status": previousStatus.rawValue,
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull()
        ]
        applyCompletionFieldsIfNeeded(status: previousStatus, fields: &undoFields, actorMemberId: actorMemberId, now: now)

        return transition(
            todo: todo,
            status: previousStatus,
            actorMemberId: actorMemberId,
            archivedAt: nil,
            archivedBy: nil,
            deletedAt: nil,
            pendingPurgeAt: nil,
            previousStatus: nil,
            updatedAt: now,
            fields: undoFields
        )
    }

    func isPurgeEligible(todo: Todo, now: Date, archivedMemberProtected: Bool) throws -> Bool {
        if let blocker = purgeBlockerError(todo: todo, archivedMemberProtected: archivedMemberProtected) {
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
        if let blocker = purgeBlockerMessage(todo: todo, archivedMemberProtected: archivedMemberProtected) {
            return .unavailable(blocker)
        }
        guard let pendingPurgeAt = todo.pendingPurgeAt else { return .requiresConfirmation }
        guard pendingPurgeAt <= now else {
            return .requiresUndoWindow(pendingPurgeAt)
        }
        return .requiresConfirmation
    }

    private func validateActor(_ actorMemberId: String) throws {
        if actorMemberId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw TodoLifecycleError.missingActorMemberId
        }
    }

    private func validateArchivedMemberProtection(_ archivedMemberProtected: Bool) throws {
        if archivedMemberProtected {
            throw TodoLifecycleError.protectedArchivedMemberTodo
        }
    }

    private func recoverableStatus(from todo: Todo) -> TodoStatus {
        if let previousStatus = todo.previousStatus, !previousStatus.isRemoved {
            return previousStatus
        }
        if todo.status.isRemoved {
            return .pending
        }
        return todo.status == .open ? .pending : todo.status
    }

    private func applyCompletionFieldsIfNeeded(
        status: TodoStatus,
        fields: inout [String: Any],
        actorMemberId: String,
        now: Date
    ) {
        guard status == .done else { return }
        fields["completed_at"] = now
        fields["completed_by"] = actorMemberId
    }

    private func purgeBlockerMessage(todo: Todo, archivedMemberProtected: Bool) -> String? {
        if todo.status != .archived {
            return "Only archived Todos can be permanently deleted."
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

    private func purgeBlockerError(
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

    // swiftlint:disable:next function_parameter_count
    private func transition(
        todo: Todo,
        status: TodoStatus,
        actorMemberId: String,
        archivedAt: Date?,
        archivedBy: String?,
        deletedAt: Date?,
        pendingPurgeAt: Date?,
        previousStatus: TodoStatus?,
        updatedAt: Date,
        fields: [String: Any]
    ) -> TodoLifecycleTransition {
        var persistedFields = fields
        persistedFields["updated_at"] = updatedAt
        persistedFields["updated_by"] = actorMemberId

        return TodoLifecycleTransition(
            todo: Todo(
                id: todo.id,
                guideId: todo.guideId,
                subscriptionId: todo.subscriptionId,
                title: todo.title,
                subjectKindOverride: todo.subjectKindOverride,
                subjectMemberIdOverride: todo.subjectMemberIdOverride,
                anchorRef: todo.anchorRef,
                anchorOffset: todo.anchorOffset,
                scheduleRule: todo.scheduleRule,
                shiftIntent: todo.shiftIntent,
                guideVersion: todo.guideVersion,
                sortOrder: todo.sortOrder,
                windowStart: todo.windowStart,
                windowEnd: todo.windowEnd,
                precision: todo.precision,
                dueAt: todo.dueAt,
                memo: todo.memo,
                status: status,
                updatedBy: actorMemberId,
                completedBy: status == .done ? (todo.completedBy ?? actorMemberId) : nil,
                completedAt: status == .done ? (todo.completedAt ?? updatedAt) : nil,
                taskType: todo.taskType,
                createdAt: todo.createdAt,
                archivedAt: archivedAt,
                archivedBy: archivedBy,
                deletedAt: deletedAt,
                pendingPurgeAt: pendingPurgeAt,
                previousStatus: previousStatus
            ),
            fields: persistedFields
        )
    }
}
