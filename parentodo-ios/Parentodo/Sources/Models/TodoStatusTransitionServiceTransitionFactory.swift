import Foundation

enum TodoLifecycleTransitionFactory {
    fileprivate struct State {
        let status: TodoStatus
        let actorMemberId: String
        let archivedAt: Date?
        let archivedBy: String?
        let deletedAt: Date?
        let pendingPurgeAt: Date?
        let previousStatus: TodoStatus?
        let updatedAt: Date
        let fields: [String: Any]
        var window: ResolvedWindow?
    }

    static func archive(
        todo: Todo,
        actorMemberId: String,
        now: Date,
        archiveRetention: TimeInterval
    ) -> TodoLifecycleTransition {
        let previousStatus = Self.recoverableStatus(from: todo)
        let pendingPurgeAt = now.addingTimeInterval(archiveRetention)
        return Self.make(
            todo: todo,
            state: State(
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
        )
    }

    /// `anchor` is the Todo's current anchor (nil: unknown). A pending restore recomputes the window from it (SR-095).
    static func restore(
        todo: Todo,
        previousStatus: TodoStatus,
        actorMemberId: String,
        now: Date,
        anchor: Date? = nil
    ) -> TodoLifecycleTransition {
        let window = ScheduleShiftReplay.restoredWindow(todo: todo, restoringTo: previousStatus, anchor: anchor)
        var fields: [String: Any] = [
            "status": previousStatus.rawValue,
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull()
        ]
        Self.applyCompletionFieldsIfNeeded(
            status: previousStatus,
            fields: &fields,
            actorMemberId: actorMemberId,
            now: now
        )
        if let window {
            fields["window_start"] = window.windowStart
            fields["window_end"] = window.windowEnd
        }
        return Self.make(
            todo: todo,
            state: State(
                status: previousStatus,
                actorMemberId: actorMemberId,
                archivedAt: nil,
                archivedBy: nil,
                deletedAt: nil,
                pendingPurgeAt: nil,
                previousStatus: nil,
                updatedAt: now,
                fields: fields,
                window: window
            )
        )
    }

    static func softDelete(
        todo: Todo,
        actorMemberId: String,
        now: Date,
        archiveRetention: TimeInterval
    ) -> TodoLifecycleTransition {
        let previousStatus = Self.recoverableStatus(from: todo)
        let pendingPurgeAt = now.addingTimeInterval(archiveRetention)
        return Self.make(
            todo: todo,
            state: State(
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
        )
    }

    /// `anchor` is the Todo's current anchor (nil: unknown). A pending restore recomputes the window from it (SR-095).
    static func undoDelete(
        todo: Todo,
        previousStatus: TodoStatus,
        actorMemberId: String,
        now: Date,
        anchor: Date? = nil
    ) -> TodoLifecycleTransition {
        let window = ScheduleShiftReplay.restoredWindow(todo: todo, restoringTo: previousStatus, anchor: anchor)
        var fields: [String: Any] = [
            "status": previousStatus.rawValue,
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull()
        ]
        Self.applyCompletionFieldsIfNeeded(
            status: previousStatus,
            fields: &fields,
            actorMemberId: actorMemberId,
            now: now
        )
        if let window {
            fields["window_start"] = window.windowStart
            fields["window_end"] = window.windowEnd
        }
        return Self.make(
            todo: todo,
            state: State(
                status: previousStatus,
                actorMemberId: actorMemberId,
                archivedAt: nil,
                archivedBy: nil,
                deletedAt: nil,
                pendingPurgeAt: nil,
                previousStatus: nil,
                updatedAt: now,
                fields: fields,
                window: window
            )
        )
    }

    private static func recoverableStatus(from todo: Todo) -> TodoStatus {
        if let previousStatus = todo.previousStatus, !previousStatus.isRemoved {
            return previousStatus
        }
        if todo.status.isRemoved {
            return .pending
        }
        return todo.status
    }

    private static func applyCompletionFieldsIfNeeded(
        status: TodoStatus,
        fields: inout [String: Any],
        actorMemberId: String,
        now: Date
    ) {
        guard status == .done else { return }
        fields["completed_at"] = now
        fields["completed_by"] = actorMemberId
    }

    private static func make(todo: Todo, state: State) -> TodoLifecycleTransition {
        var persistedFields = state.fields
        persistedFields["updated_at"] = state.updatedAt
        persistedFields["updated_by"] = state.actorMemberId
        return TodoLifecycleTransition(
            todo: todo.lifecycleCopy(using: state),
            fields: persistedFields
        )
    }
}

private extension Todo {
    func lifecycleCopy(using state: TodoLifecycleTransitionFactory.State) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            sourceGuideId: sourceGuideId,
            sourceGuideItemId: sourceGuideItemId,
            subscriptionId: subscriptionId,
            title: title,
            subjectKindOverride: subjectKindOverride,
            subjectMemberIdOverride: subjectMemberIdOverride,
            anchorRef: anchorRef,
            anchorOffset: anchorOffset,
            scheduleRule: scheduleRule,
            shiftIntent: shiftIntent,
            guideVersion: guideVersion,
            sortOrder: sortOrder,
            windowStart: state.window?.windowStart ?? windowStart,
            windowEnd: state.window?.windowEnd ?? windowEnd,
            precision: precision,
            dueAt: dueAt,
            memo: memo,
            status: state.status,
            updatedBy: state.actorMemberId,
            completedBy: state.status == .done ? (completedBy ?? state.actorMemberId) : nil,
            completedAt: state.status == .done ? (completedAt ?? state.updatedAt) : nil,
            occurredOn: state.status == .done ? occurredOn : nil,
            taskType: taskType,
            createdAt: createdAt,
            archivedAt: state.archivedAt,
            archivedBy: state.archivedBy,
            deletedAt: state.deletedAt,
            pendingPurgeAt: state.pendingPurgeAt,
            previousStatus: state.previousStatus
        )
    }
}
