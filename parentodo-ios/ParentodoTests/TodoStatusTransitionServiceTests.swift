import Foundation
import Testing
@testable import Parentodo

@Suite("Todo status transition service")
struct TodoStatusTransitionServiceTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let actorMemberId = "parent-1"
    private var purgeAt: Date { now.addingTimeInterval(30 * 24 * 60 * 60) }
    private var service: TodoStatusTransitionService { TodoStatusTransitionService() }

    @Test("archive stores previous status and 30-day pending purge deadline")
    func archiveStoresPendingPurgeDeadline() throws {
        let transition = try service.archive(todo: makeTodo(status: .done), actorMemberId: actorMemberId, now: now)

        #expect(transition.todo.status == .archived)
        #expect(transition.todo.previousStatus == .done)
        #expect(transition.todo.completedAt == nil)
        #expect(transition.todo.completedBy == nil)
        #expect(transition.todo.archivedAt == nil)
        #expect(transition.todo.archivedBy == nil)
        #expect(transition.todo.deletedAt == nil)
        #expect(transition.todo.pendingPurgeAt == purgeAt)
        #expect(transition.fields["status"] as? String == TodoStatus.archived.rawValue)
        #expect(transition.fields["completed_at"] is NSNull)
        #expect(transition.fields["completed_by"] is NSNull)
        #expect(transition.fields["archived_at"] is NSNull)
        #expect(transition.fields["archived_by"] is NSNull)
        #expect(transition.fields["deleted_at"] is NSNull)
        #expect(transition.fields["pending_purge_at"] as? Date == purgeAt)
        #expect(transition.fields["previous_status"] as? String == TodoStatus.done.rawValue)
    }

    @Test("archive allows canonical recoverable statuses")
    func archiveAllowsCanonicalRecoverableStatuses() throws {
        let cases: [(TodoStatus, TodoStatus)] = [
            (.pending, .pending),
            (.done, .done),
            (.skipped, .skipped)
        ]
        for (status, expectedPrevious) in cases {
            let transition = try service.archive(todo: makeTodo(status: status), actorMemberId: actorMemberId, now: now)
            #expect(transition.todo.status == .archived)
            #expect(transition.todo.previousStatus == expectedPrevious)
        }

        #expect(throws: (any Error).self) {
            try service.archive(todo: makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending), actorMemberId: actorMemberId, now: now)
        }
        #expect(throws: (any Error).self) {
            try service.archive(todo: makeTodo(status: .deleted, pendingPurgeAt: purgeAt, previousStatus: .pending), actorMemberId: actorMemberId, now: now)
        }
    }

    @Test("legacy open status remains an archive compatibility case")
    func archiveAllowsLegacyOpenCompatibilityStatus() throws {
        let transition = try service.archive(todo: makeTodo(status: .open), actorMemberId: actorMemberId, now: now)
        #expect(transition.todo.status == .archived)
        #expect(transition.todo.previousStatus == .pending)
    }

    @Test("restore recovers previous status and clears lifecycle fields")
    func restoreRecoversPreviousStatus() throws {
        for previousStatus in [TodoStatus.pending, .done, .skipped] {
            let archived = makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: previousStatus)
            let transition = try service.restore(todo: archived, actorMemberId: actorMemberId, now: now)

            #expect(transition.todo.status == previousStatus)
            #expect(transition.todo.previousStatus == nil)
            #expect(transition.todo.pendingPurgeAt == nil)
            #expect(transition.fields["pending_purge_at"] is NSNull)
            #expect(transition.fields["previous_status"] is NSNull)
            if previousStatus == .done {
                #expect(transition.todo.completedAt == now)
                #expect(transition.todo.completedBy == actorMemberId)
                #expect(transition.fields["completed_at"] as? Date == now)
                #expect(transition.fields["completed_by"] as? String == actorMemberId)
            }
        }

        #expect(throws: (any Error).self) {
            try service.restore(todo: makeTodo(status: .archived, pendingPurgeAt: purgeAt), actorMemberId: actorMemberId, now: now)
        }
    }

    @Test("soft delete is a compatibility alias for archive")
    func softDeleteAliasesArchive() throws {
        let transition = try service.softDelete(todo: makeTodo(status: .pending), actorMemberId: actorMemberId, now: now)

        #expect(transition.todo.status == .archived)
        #expect(transition.todo.previousStatus == .pending)
        #expect(transition.todo.deletedAt == nil)
        #expect(transition.todo.pendingPurgeAt == purgeAt)
    }

    @Test("undo delete restores archived todo before purge")
    func undoDeleteRestoresArchivedTodo() throws {
        let archived = makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .done)
        let transition = try service.undoDelete(todo: archived, actorMemberId: actorMemberId, now: now)

        #expect(transition.todo.status == .done)
        #expect(transition.todo.pendingPurgeAt == nil)
        #expect(transition.todo.previousStatus == nil)
        #expect(transition.fields["pending_purge_at"] is NSNull)
    }

    @Test("purge eligibility uses archived pending purge deadline")
    func purgeEligibilityUsesArchivedDeadline() throws {
        let waiting = makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending)

        #expect(throws: (any Error).self) {
            try service.isPurgeEligible(todo: waiting, now: purgeAt.addingTimeInterval(-1), archivedMemberProtected: false)
        }
        #expect(try service.isPurgeEligible(todo: waiting, now: purgeAt, archivedMemberProtected: false))
        #expect(throws: (any Error).self) {
            try service.isPurgeEligible(todo: waiting, now: purgeAt, archivedMemberProtected: true)
        }
        #expect(throws: (any Error).self) {
            try service.isPurgeEligible(todo: makeTodo(status: .pending), now: purgeAt, archivedMemberProtected: false)
        }
    }

    @Test("purge confirmation state exposes waiting and confirmation")
    func purgeConfirmationState() {
        let waiting = makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending)
        #expect(service.purgeConfirmationState(todo: waiting, now: now, archivedMemberProtected: false) == .requiresUndoWindow(purgeAt))
        #expect(service.purgeConfirmationState(todo: waiting, now: purgeAt, archivedMemberProtected: false) == .requiresConfirmation)
        #expect(service.purgeConfirmationState(todo: makeTodo(status: .pending), now: now, archivedMemberProtected: false) == .unavailable("Only archived Todos can be permanently deleted."))
    }

    @Test("invalid actors and protected archived members are blocked")
    func validationBlocksMissingActorAndProtectedMember() {
        #expect(throws: (any Error).self) {
            try service.archive(todo: makeTodo(status: .pending), actorMemberId: " ", now: now)
        }
        #expect(throws: (any Error).self) {
            try service.restore(
                todo: makeTodo(status: .archived, pendingPurgeAt: purgeAt, previousStatus: .pending),
                actorMemberId: actorMemberId,
                now: now,
                archivedMemberProtected: true
            )
        }
    }

    private func makeTodo(
        status: TodoStatus,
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
            pendingPurgeAt: pendingPurgeAt,
            previousStatus: previousStatus
        )
    }
}
