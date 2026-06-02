import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable type_body_length
@Suite("Todo update mutation validation")
struct TodoUpdateMutationValidatorTests {
    @Test("batch update rejects legacy write fields before repository persistence starts")
    @MainActor func batchUpdateRejectsLegacyFieldsBeforePersistence() async {
        let repo = TodoRepository()

        await expectMutationError("Todo update contains unsupported legacy field: assigned_member_id.") {
            try await repo.batchUpdateTodos(
                familyId: "family-1",
                updates: [
                    (todoId: "todo-1", fields: ["assigned_member_id": "child-1"])
                ],
                actorMemberId: "parent-1"
            )
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("batch update rejects invalid window before repository persistence starts")
    @MainActor func batchUpdateRejectsInvalidWindowBeforePersistence() async {
        let repo = TodoRepository()

        await expectMutationError("Todo schedule start must be on or before the end date.") {
            try await repo.batchUpdateTodos(
                familyId: "family-1",
                updates: [
                    (
                        todoId: "todo-1",
                        fields: [
                            "window_start": "2026-05-03",
                            "window_end": "2026-05-01"
                        ]
                    )
                ],
                actorMemberId: "parent-1"
            )
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("batch update rejects caller-supplied audit fields before repository persistence starts")
    @MainActor func batchUpdateRejectsAuditFieldsBeforePersistence() async {
        let repo = TodoRepository()

        await expectMutationError("Todo update contains repository-managed audit field: completed_by.") {
            try await repo.batchUpdateTodos(
                familyId: "family-1",
                updates: [
                    (todoId: "todo-1", fields: ["completed_by": "parent-1"])
                ],
                actorMemberId: "parent-1"
            )
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("batch update rejects invalid status payload before repository persistence starts")
    @MainActor func batchUpdateRejectsInvalidStatusBeforePersistence() async {
        let repo = TodoRepository()

        await expectMutationError("Choose a valid Todo status before saving changes.") {
            try await repo.batchUpdateTodos(
                familyId: "family-1",
                updates: [
                    (todoId: "todo-1", fields: ["status": "open"])
                ],
                actorMemberId: "parent-1"
            )
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("batch update rejects lifecycle payloads missing previous status before persistence starts")
    @MainActor func batchUpdateRejectsLifecyclePayloadsMissingPreviousStatusBeforePersistence() async {
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let cases: [(fields: [String: Any], message: String)] = [
            (
                [
                    "status": TodoStatus.archived.rawValue,
                    "archived_at": timestamp,
                    "archived_by": "parent-1"
                ],
                "Archived Todos require a recoverable previous status before saving."
            ),
            (
                [
                    "status": TodoStatus.deleted.rawValue,
                    "deleted_at": timestamp,
                    "pending_purge_at": timestamp.addingTimeInterval(300)
                ],
                "Deleted Todos require a recoverable previous status before saving."
            )
        ]

        for testCase in cases {
            let repo = TodoRepository()
            await expectMutationError(testCase.message) {
                try await repo.batchUpdateTodos(
                    familyId: "family-1",
                    updates: [(todoId: "todo-1", fields: testCase.fields)],
                    actorMemberId: "parent-1"
                )
            }
            #expect(repo.mutationPersistenceStartedForTesting == false)
        }
    }

    @Test("toggle status rejects legacy open status before repository persistence starts")
    @MainActor func toggleStatusRejectsOpenBeforePersistence() async {
        let repo = TodoRepository()

        await expectMutationError("Choose a pending or completed Todo before saving this status change.") {
            try await repo.toggleTodoStatus(
                familyId: "family-1",
                todoId: "todo-1",
                currentStatus: .open,
                actorMemberId: "parent-1"
            )
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("FamilyDataStore rejects legacy open status before repository write")
    @MainActor func familyDataStoreRejectsOpenStatusBeforeRepositoryWrite() {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            )
        ]
        store.todos = [makeTodo(status: .open)]

        store.toggleTodo("todo-1")

        #expect(store.todos[0].status == .open)
        #expect(store.lastError == "Choose a pending or completed Todo before saving this status change.")
        #expect(repo.toggleCalled == false)
    }

    @Test("batch update rejects unsupported shift offset fields before repository persistence starts")
    @MainActor func batchUpdateRejectsUnsupportedShiftOffsetBeforePersistence() async {
        let repo = TodoRepository()

        await expectMutationError("shiftIntent.relativeOffset uses unsupported schedule fields: hour.") {
            try await repo.batchUpdateTodos(
                familyId: "family-1",
                updates: [
                    (
                        todoId: "todo-1",
                        fields: [
                            "shift_intent": [
                                "kind": "relativeOffset",
                                "offset": ["hour": 1]
                            ]
                        ]
                    )
                ],
                actorMemberId: "parent-1"
            )
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("task type update rejects blank Todo id before repository persistence starts")
    @MainActor func taskTypeUpdateRejectsBlankTodoIdBeforePersistence() async {
        let repo = TodoRepository()

        await expectMutationError("Choose a valid Todo before saving changes.") {
            try await repo.updateTaskTypes(
                familyId: "family-1",
                updates: [(todoId: " ", taskType: .hardLegalDeadline)],
                actorMemberId: "parent-1"
            )
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("materialized done Todo requires completion actor and timestamp")
    func materializedDoneTodoRequiresCompletionAuditFields() {
        let todo = Todo(
            id: "todo-1",
            guideId: nil,
            title: "Done without audit",
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .done,
            updatedBy: "parent-1",
            completedBy: nil,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )

        #expect(throws: (any Error).self) {
            try TodoUpdateMutationValidator.validateMaterializedTodo(todo)
        }
    }

    @MainActor
    private func expectMutationError(
        _ expectedMessage: String,
        operation: @MainActor () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("Expected update validation to throw")
        } catch {
            #expect(error.localizedDescription == expectedMessage)
        }
    }

    private func makeTodo(status: TodoStatus) -> Todo {
        Todo(
            id: "todo-1",
            guideId: nil,
            title: "Status validation",
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            updatedBy: "parent-1",
            completedBy: nil,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
// swiftlint:enable type_body_length
