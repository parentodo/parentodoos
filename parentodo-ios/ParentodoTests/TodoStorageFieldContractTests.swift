import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Todo storage fields")
struct TodoStorageFieldContractTests {
    @Test("status mutation fields write actor and timestamp completion contract")
    @MainActor func statusMutationFieldsWriteActorAndTimestampContract() throws {
        let repo = TodoRepository()

        let completeFields = repo.statusToggleFields(
            currentStatus: .pending,
            actorMemberId: "parent-actor"
        )

        #expect(completeFields["status"] as? String == TodoStatus.done.rawValue)
        #expect(completeFields["updated_by"] as? String == "parent-actor")
        #expect(completeFields["updated_at"] is FieldValue)
        #expect(completeFields["completed_by"] as? String == "parent-actor")
        #expect(completeFields["completed_at"] is FieldValue)


        let reopenFields = repo.statusToggleFields(
            currentStatus: .done,
            actorMemberId: "parent-actor"
        )

        #expect(reopenFields["status"] as? String == TodoStatus.pending.rawValue)
        #expect(reopenFields["updated_by"] as? String == "parent-actor")
        #expect(reopenFields["updated_at"] is FieldValue)
        #expect(reopenFields["completed_by"] is NSNull)
        #expect(reopenFields["completed_at"] is NSNull)
    }

    @Test("batch mutation fields normalize actor and completion timestamps")
    @MainActor func batchMutationFieldsNormalizeActorAndCompletionTimestamps() throws {
        let repo = TodoRepository()

        let doneFields = repo.normalizedBatchUpdateFields(
            ["status": TodoStatus.done.rawValue],
            actorMemberId: "batch-actor"
        )

        #expect(doneFields["status"] as? String == TodoStatus.done.rawValue)
        #expect(doneFields["updated_by"] as? String == "batch-actor")
        #expect(doneFields["updated_at"] is FieldValue)
        #expect(doneFields["completed_by"] as? String == "batch-actor")
        #expect(doneFields["completed_at"] is FieldValue)

        let pendingFields = repo.normalizedBatchUpdateFields(
            ["status": TodoStatus.pending.rawValue],
            actorMemberId: "batch-actor"
        )

        #expect(pendingFields["updated_by"] as? String == "batch-actor")
        #expect(pendingFields["updated_at"] is FieldValue)
        #expect(pendingFields["completed_by"] is NSNull)
        #expect(pendingFields["completed_at"] is NSNull)

        let nonStatusFields = repo.normalizedBatchUpdateFields(
            ["memo": "keep existing completion state"],
            actorMemberId: "batch-actor"
        )

        #expect(nonStatusFields["memo"] as? String == "keep existing completion state")
        #expect(nonStatusFields["updated_by"] as? String == "batch-actor")
        #expect(nonStatusFields["updated_at"] is FieldValue)
        #expect(nonStatusFields["completed_by"] == nil)
        #expect(nonStatusFields["completed_at"] == nil)
    }

    @Test("lifecycle transition storage fields enforce recoverable metadata")
    @MainActor func lifecycleTransitionStorageFieldsEnforceRecoverableMetadata() throws {
        let service = TodoStatusTransitionService(undoWindow: 300)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let actorMemberId = "lifecycle-actor"

        let pendingTodo = makeLifecycleStorageTodo(status: .pending)
        let archived = try service.archive(
            todo: pendingTodo,
            actorMemberId: actorMemberId,
            now: now
        )

        try assertLifecycleFields(
            archived.fields,
            status: .archived,
            updatedBy: actorMemberId,
            pendingPurgeAt: now.addingTimeInterval(30 * 24 * 60 * 60),
            previousStatus: .pending,
            clearedKeys: ["archived_at", "archived_by", "deleted_at"]
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(archived.todo)

        let restored = try service.restore(
            todo: archived.todo,
            actorMemberId: actorMemberId,
            now: now.addingTimeInterval(1)
        )

        try assertLifecycleFields(
            restored.fields,
            status: .pending,
            updatedBy: actorMemberId,
            clearedKeys: [
                "archived_at",
                "archived_by",
                "deleted_at",
                "pending_purge_at",
                "previous_status"
            ]
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(restored.todo)

        let deleted = try service.softDelete(
            todo: pendingTodo,
            actorMemberId: actorMemberId,
            now: now
        )

        try assertLifecycleFields(
            deleted.fields,
            status: .archived,
            updatedBy: actorMemberId,
            pendingPurgeAt: now.addingTimeInterval(30 * 24 * 60 * 60),
            previousStatus: .pending,
            clearedKeys: ["archived_at", "archived_by", "deleted_at"]
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(deleted.todo)

        let undone = try service.undoDelete(
            todo: deleted.todo,
            actorMemberId: actorMemberId,
            now: now.addingTimeInterval(2)
        )

        try assertLifecycleFields(
            undone.fields,
            status: .pending,
            updatedBy: actorMemberId,
            clearedKeys: [
                "archived_at",
                "archived_by",
                "deleted_at",
                "pending_purge_at",
                "previous_status"
            ]
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(undone.todo)
    }

}
