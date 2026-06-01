import Foundation
import Testing
@testable import Parentodo

// swiftlint:disable type_body_length
@Suite("Todo status transition service")
struct TodoStatusTransitionServiceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let actorMemberId = "parent-1"

    @Test("archive stores previous status and archive metadata")
    func archiveStoresPreviousStatusAndMetadata() throws {
        let transition = try service.archive(
            todo: makeTodo(status: .done),
            actorMemberId: actorMemberId,
            now: now
        )

        #expect(transition.todo.status == .archived)
        #expect(transition.todo.previousStatus == .done)
        #expect(transition.todo.archivedAt == now)
        #expect(transition.todo.archivedBy == actorMemberId)
        #expect(transition.todo.deletedAt == nil)
        #expect(transition.todo.pendingPurgeAt == nil)
        #expect(transition.fields["status"] as? String == TodoStatus.archived.rawValue)
        #expect(transition.fields["previous_status"] as? String == TodoStatus.done.rawValue)
    }

    @Test("archive allows only recoverable non-removed statuses before persistence")
    func archiveAllowsOnlyRecoverableNonRemovedStatuses() throws {
        let expectedPreviousStatuses: [(TodoStatus, TodoStatus)] = [
            (.pending, .pending),
            (.open, .pending),
            (.done, .done),
            (.skipped, .skipped)
        ]

        for (status, previousStatus) in expectedPreviousStatuses {
            let transition = try service.archive(
                todo: makeTodo(status: status),
                actorMemberId: actorMemberId,
                now: now
            )

            #expect(transition.todo.status == .archived)
            #expect(transition.todo.previousStatus == previousStatus)
            #expect(transition.fields["status"] as? String == TodoStatus.archived.rawValue)
            #expect(transition.fields["previous_status"] as? String == previousStatus.rawValue)
        }

        #expect(throws: TodoLifecycleError.invalidTransition(from: .archived, action: .archive)) {
            try service.archive(
                todo: makeTodo(status: .archived, previousStatus: .pending),
                actorMemberId: actorMemberId,
                now: now
            )
        }
        #expect(throws: TodoLifecycleError.invalidTransition(from: .deleted, action: .archive)) {
            try service.archive(
                todo: makeTodo(status: .deleted, previousStatus: .pending),
                actorMemberId: actorMemberId,
                now: now
            )
        }
    }

    @Test("restore recovers previous non-removed status")
    func restoreRecoversPreviousStatus() throws {
        let archived = makeTodo(
            status: .archived,
            archivedAt: now,
            archivedBy: actorMemberId,
            previousStatus: .skipped
        )

        let transition = try service.restore(todo: archived, actorMemberId: actorMemberId, now: now)

        #expect(transition.todo.status == .skipped)
        #expect(transition.todo.previousStatus == nil)
        #expect(transition.todo.archivedAt == nil)
        #expect(transition.todo.archivedBy == nil)
        #expect(transition.fields["status"] as? String == TodoStatus.skipped.rawValue)
        #expect(transition.fields["previous_status"] is NSNull)
    }

    @Test("restore requires archived state and recovers exactly the stored previous status")
    func restoreRequiresArchivedStateAndStoredPreviousStatus() throws {
        for previousStatus in [TodoStatus.pending, .done, .skipped] {
            let archived = makeTodo(
                status: .archived,
                archivedAt: now,
                archivedBy: actorMemberId,
                previousStatus: previousStatus
            )

            let transition = try service.restore(todo: archived, actorMemberId: actorMemberId, now: now)

            #expect(transition.todo.status == previousStatus)
            #expect(transition.todo.previousStatus == nil)
            #expect(transition.todo.archivedAt == nil)
            #expect(transition.todo.archivedBy == nil)
            #expect(transition.fields["status"] as? String == previousStatus.rawValue)
            #expect(transition.fields["archived_at"] is NSNull)
            #expect(transition.fields["archived_by"] is NSNull)
            #expect(transition.fields["previous_status"] is NSNull)
        }

        #expect(throws: TodoLifecycleError.invalidTransition(from: .pending, action: .restore)) {
            try service.restore(todo: makeTodo(status: .pending), actorMemberId: actorMemberId, now: now)
        }
        #expect(throws: TodoLifecycleError.missingPreviousStatus(action: .restore)) {
            try service.restore(
                todo: makeTodo(status: .archived, previousStatus: .deleted),
                actorMemberId: actorMemberId,
                now: now
            )
        }
    }

    @Test("soft delete enters deleted state with undo deadline")
    func softDeleteSetsDeleteAndPurgeFields() throws {
        let transition = try service.softDelete(
            todo: makeTodo(status: .pending),
            actorMemberId: actorMemberId,
            now: now
        )

        #expect(transition.todo.status == .deleted)
        #expect(transition.todo.previousStatus == .pending)
        #expect(transition.todo.deletedAt == now)
        #expect(transition.todo.pendingPurgeAt == now.addingTimeInterval(300))
        #expect(transition.fields["status"] as? String == TodoStatus.deleted.rawValue)
        #expect(transition.fields["deleted_at"] as? Date == now)
        #expect(transition.fields["pending_purge_at"] as? Date == now.addingTimeInterval(300))
    }

    @Test("undo delete restores previous status and clears purge fields")
    func undoDeleteRestoresPreviousStatus() throws {
        let deleted = makeTodo(
            status: .deleted,
            deletedAt: now,
            pendingPurgeAt: now.addingTimeInterval(300),
            previousStatus: .done
        )

        let transition = try service.undoDelete(todo: deleted, actorMemberId: actorMemberId, now: now)

        #expect(transition.todo.status == .done)
        #expect(transition.todo.deletedAt == nil)
        #expect(transition.todo.pendingPurgeAt == nil)
        #expect(transition.todo.previousStatus == nil)
        #expect(transition.fields["deleted_at"] is NSNull)
        #expect(transition.fields["pending_purge_at"] is NSNull)
    }

    @Test("undo delete rejects malformed deleted state before persistence")
    func undoDeleteRejectsMalformedDeletedStateBeforePersistence() {
        #expect(throws: TodoLifecycleError.missingDeletedAt(action: .undoDelete)) {
            try service.undoDelete(
                todo: makeTodo(
                    status: .deleted,
                    pendingPurgeAt: now.addingTimeInterval(300),
                    previousStatus: .pending
                ),
                actorMemberId: actorMemberId,
                now: now
            )
        }
        #expect(throws: TodoLifecycleError.missingPendingPurgeAt(action: .undoDelete)) {
            try service.undoDelete(
                todo: makeTodo(
                    status: .deleted,
                    deletedAt: now,
                    previousStatus: .pending
                ),
                actorMemberId: actorMemberId,
                now: now
            )
        }
        #expect(throws: TodoLifecycleError.missingPreviousStatus(action: .undoDelete)) {
            try service.undoDelete(
                todo: makeTodo(
                    status: .deleted,
                    deletedAt: now,
                    pendingPurgeAt: now.addingTimeInterval(300)
                ),
                actorMemberId: actorMemberId,
                now: now
            )
        }
    }

    @Test("purge eligibility rejects early attempts before persistence")
    func purgeEligibilityRequiresDeadlineAndNoProtection() throws {
        let deleted = makeTodo(
            status: .deleted,
            deletedAt: now,
            pendingPurgeAt: now.addingTimeInterval(300),
            previousStatus: .pending
        )

        #expect(throws: TodoLifecycleError.purgeWindowNotElapsed) {
            try service.isPurgeEligible(
                todo: deleted,
                now: now.addingTimeInterval(299),
                archivedMemberProtected: false
            )
        }
        #expect(try service.isPurgeEligible(
            todo: deleted,
            now: now.addingTimeInterval(300),
            archivedMemberProtected: false
        ))
        #expect(throws: TodoLifecycleError.protectedArchivedMemberTodo) {
            try service.isPurgeEligible(
                todo: deleted,
                now: now.addingTimeInterval(300),
                archivedMemberProtected: true
            )
        }
        #expect(throws: TodoLifecycleError.missingDeletedAt(action: .purge)) {
            try service.isPurgeEligible(
                todo: makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .pending),
                now: now,
                archivedMemberProtected: false
            )
        }
        #expect(throws: TodoLifecycleError.missingPendingPurgeAt(action: .purge)) {
            try service.isPurgeEligible(
                todo: makeTodo(status: .deleted, deletedAt: now, previousStatus: .pending),
                now: now,
                archivedMemberProtected: false
            )
        }
    }

    @Test("archived member protection blocks mutable lifecycle transitions before persistence")
    func archivedMemberProtectionBlocksMutableTransitionsBeforePersistence() {
        #expect(throws: TodoLifecycleError.protectedArchivedMemberTodo) {
            try service.softDelete(
                todo: makeTodo(status: .pending),
                actorMemberId: actorMemberId,
                now: now,
                archivedMemberProtected: true
            )
        }
        #expect(throws: TodoLifecycleError.protectedArchivedMemberTodo) {
            try service.restore(
                todo: makeTodo(
                    status: .archived,
                    archivedAt: now,
                    archivedBy: actorMemberId,
                    previousStatus: .pending
                ),
                actorMemberId: actorMemberId,
                now: now,
                archivedMemberProtected: true
            )
        }
        #expect(throws: TodoLifecycleError.protectedArchivedMemberTodo) {
            try service.undoDelete(
                todo: makeTodo(
                    status: .deleted,
                    deletedAt: now,
                    pendingPurgeAt: now,
                    previousStatus: .pending
                ),
                actorMemberId: actorMemberId,
                now: now,
                archivedMemberProtected: true
            )
        }
    }

    @Test("purge confirmation state exposes undo window and confirmation")
    func purgeConfirmationStateExposesUndoWindowAndConfirmation() {
        let waiting = makeTodo(
            status: .deleted,
            deletedAt: now,
            pendingPurgeAt: now.addingTimeInterval(300),
            previousStatus: .pending
        )
        #expect(service.purgeConfirmationState(
            todo: waiting,
            now: now,
            archivedMemberProtected: false
        ) == .requiresUndoWindow(now.addingTimeInterval(300)))

        let eligible = makeTodo(
            status: .deleted,
            deletedAt: now,
            pendingPurgeAt: now,
            previousStatus: .pending
        )
        #expect(service.purgeConfirmationState(
            todo: eligible,
            now: now,
            archivedMemberProtected: false
        ) == .requiresConfirmation)
    }

    @Test("purge confirmation state blocks invalid rows before persistence")
    func purgeConfirmationStateBlocksInvalidRowsBeforePersistence() {
        let eligible = makeTodo(
            status: .deleted,
            deletedAt: now,
            pendingPurgeAt: now,
            previousStatus: .pending
        )
        #expect(service.purgeConfirmationState(
            todo: makeTodo(status: .pending),
            now: now,
            archivedMemberProtected: false
        ) == .unavailable("Only deleted Todos can be permanently deleted."))
        #expect(service.purgeConfirmationState(
            todo: makeTodo(status: .deleted, pendingPurgeAt: now, previousStatus: .pending),
            now: now,
            archivedMemberProtected: false
        ) == .unavailable("This deleted Todo is missing its deletion timestamp."))
        #expect(service.purgeConfirmationState(
            todo: makeTodo(status: .deleted, deletedAt: now, previousStatus: .pending),
            now: now,
            archivedMemberProtected: false
        ) == .unavailable("This deleted Todo is missing its purge deadline."))
        #expect(service.purgeConfirmationState(
            todo: makeTodo(status: .deleted, deletedAt: now, pendingPurgeAt: now),
            now: now,
            archivedMemberProtected: false
        ) == .unavailable("This Todo cannot be restored because its previous status is missing."))
        #expect(service.purgeConfirmationState(
            todo: eligible,
            now: now,
            archivedMemberProtected: true
        ) == .unavailable("This Todo must be retained while its archived member history is protected."))
    }

    @Test("archive and restore form a complete runtime and persistence round trip")
    func archiveRestoreRoundTripCarriesActorAndClearsLifecycleFields() throws {
        let archived = try service.archive(
            todo: makeTodo(status: .skipped),
            actorMemberId: actorMemberId,
            now: now
        )

        #expect(archived.todo.status == .archived)
        #expect(archived.todo.previousStatus == .skipped)
        #expect(archived.todo.updatedBy == actorMemberId)
        #expect(archived.fields["updated_at"] as? Date == now)
        #expect(archived.fields["updated_by"] as? String == actorMemberId)
        #expect(archived.fields["archived_at"] as? Date == now)
        #expect(archived.fields["archived_by"] as? String == actorMemberId)
        #expect(archived.fields["previous_status"] as? String == TodoStatus.skipped.rawValue)

        let restored = try service.restore(
            todo: archived.todo,
            actorMemberId: actorMemberId,
            now: now.addingTimeInterval(1)
        )

        #expect(restored.todo.status == .skipped)
        #expect(restored.todo.previousStatus == nil)
        #expect(restored.todo.archivedAt == nil)
        #expect(restored.todo.archivedBy == nil)
        #expect(restored.todo.updatedBy == actorMemberId)
        #expect(restored.fields["updated_at"] as? Date == now.addingTimeInterval(1))
        #expect(restored.fields["updated_by"] as? String == actorMemberId)
        #expect(restored.fields["archived_at"] is NSNull)
        #expect(restored.fields["archived_by"] is NSNull)
        #expect(restored.fields["deleted_at"] is NSNull)
        #expect(restored.fields["pending_purge_at"] is NSNull)
        #expect(restored.fields["previous_status"] is NSNull)
    }

    @Test("soft delete and undo form a complete runtime and persistence round trip")
    func softDeleteUndoRoundTripCarriesUndoWindowAndClearsDeleteFields() throws {
        let deleted = try service.softDelete(
            todo: makeTodo(status: .done),
            actorMemberId: actorMemberId,
            now: now
        )

        #expect(deleted.todo.status == .deleted)
        #expect(deleted.todo.previousStatus == .done)
        #expect(deleted.todo.deletedAt == now)
        #expect(deleted.todo.pendingPurgeAt == now.addingTimeInterval(300))
        #expect(deleted.todo.updatedBy == actorMemberId)
        #expect(deleted.fields["updated_at"] as? Date == now)
        #expect(deleted.fields["updated_by"] as? String == actorMemberId)
        #expect(deleted.fields["deleted_at"] as? Date == now)
        #expect(deleted.fields["pending_purge_at"] as? Date == now.addingTimeInterval(300))
        #expect(deleted.fields["previous_status"] as? String == TodoStatus.done.rawValue)

        let restored = try service.undoDelete(
            todo: deleted.todo,
            actorMemberId: actorMemberId,
            now: now.addingTimeInterval(1)
        )

        #expect(restored.todo.status == .done)
        #expect(restored.todo.previousStatus == nil)
        #expect(restored.todo.deletedAt == nil)
        #expect(restored.todo.pendingPurgeAt == nil)
        #expect(restored.todo.updatedBy == actorMemberId)
        #expect(restored.fields["updated_at"] as? Date == now.addingTimeInterval(1))
        #expect(restored.fields["updated_by"] as? String == actorMemberId)
        #expect(restored.fields["archived_at"] is NSNull)
        #expect(restored.fields["archived_by"] is NSNull)
        #expect(restored.fields["deleted_at"] is NSNull)
        #expect(restored.fields["pending_purge_at"] is NSNull)
        #expect(restored.fields["previous_status"] is NSNull)
    }

    @Test("invalid lifecycle transitions are rejected before save")
    func invalidTransitionsAreRejected() {
        #expect(throws: TodoLifecycleError.invalidTransition(from: .deleted, action: .archive)) {
            try service.archive(todo: makeTodo(status: .deleted), actorMemberId: actorMemberId, now: now)
        }
        #expect(throws: TodoLifecycleError.missingPreviousStatus(action: .undoDelete)) {
            try service.undoDelete(
                todo: makeTodo(status: .deleted, deletedAt: now, pendingPurgeAt: now),
                actorMemberId: actorMemberId,
                now: now
            )
        }
        #expect(throws: TodoLifecycleError.missingActorMemberId) {
            try service.softDelete(todo: makeTodo(status: .pending), actorMemberId: " ", now: now)
        }
    }

    private var service: TodoStatusTransitionService {
        TodoStatusTransitionService()
    }

    private func makeTodo(
        status: TodoStatus,
        archivedAt: Date? = nil,
        archivedBy: String? = nil,
        deletedAt: Date? = nil,
        pendingPurgeAt: Date? = nil,
        previousStatus: TodoStatus? = nil
    ) -> Todo {
        Todo(
            id: "todo-1",
            guideId: nil,
            title: "Lifecycle Todo",
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: "2026-05-31",
            windowEnd: "2026-05-31",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: status == .done ? now : nil,
            taskType: nil,
            createdAt: now,
            archivedAt: archivedAt,
            archivedBy: archivedBy,
            deletedAt: deletedAt,
            pendingPurgeAt: pendingPurgeAt,
            previousStatus: previousStatus
        )
    }
}
// swiftlint:enable type_body_length
