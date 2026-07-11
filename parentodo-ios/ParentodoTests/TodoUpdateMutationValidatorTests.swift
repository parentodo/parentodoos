import Testing
import Foundation
@testable import Parentodo

// swiftlint:disable type_body_length
@Suite("Todo update mutation validation")
struct TodoUpdateMutationValidatorTests {
    @Test("validator accepts canonical update, shift, task type, and audited completion")
    func validatorAcceptsCanonicalMutations() throws {
        try TodoUpdateMutationValidator.validateBatchUpdate(
            familyId: "family-1",
            updates: [
                (
                    todoId: "todo-1",
                    fields: [
                        "title": "Updated",
                        "status": TodoStatus.pending.rawValue,
                        "shift_intent": [
                            "kind": "relativeOffset",
                            "offset": ["day": 1]
                        ]
                    ]
                )
            ],
            actorMemberId: "parent-1"
        )
        try TodoUpdateMutationValidator.validateTaskTypeUpdate(
            familyId: "family-1",
            updates: [(todoId: "todo-1", taskType: .hardLegalDeadline)],
            actorMemberId: "parent-1"
        )

        let completedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let todo = Todo(
            id: "todo-1",
            guideId: nil,
            title: "Completed",
            shiftIntent: .pinned(
                start: "2026-05-01",
                end: "2026-05-01",
                precision: .day
            ),
            sortOrder: Int.max,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .done,
            updatedBy: "parent-1",
            completedBy: "parent-1",
            completedAt: completedAt,
            taskType: nil,
            createdAt: nil
        )
        try TodoUpdateMutationValidator.validateMaterializedTodo(todo)
    }
    @Test("validator rejects legacy write fields")
    @MainActor func validatorRejectsLegacyFields() async {
        await expectMutationError("Todo update contains unsupported legacy field: assigned_member_id.") {
            try TodoUpdateMutationValidator.validateBatchUpdate(
                familyId: "family-1",
                updates: [
                    (todoId: "todo-1", fields: ["assigned_member_id": "child-1"])
                ],
                actorMemberId: "parent-1"
            )
        }
    }

    @Test("validator rejects invalid window")
    @MainActor func validatorRejectsInvalidWindow() async {
        await expectMutationError("Todo schedule start must be on or before the end date.") {
            try TodoUpdateMutationValidator.validateBatchUpdate(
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
    }

    @Test("validator rejects caller-supplied audit fields")
    @MainActor func validatorRejectsAuditFields() async {
        await expectMutationError("Todo update contains repository-managed audit field: completed_by.") {
            try TodoUpdateMutationValidator.validateBatchUpdate(
                familyId: "family-1",
                updates: [
                    (todoId: "todo-1", fields: ["completed_by": "parent-1"])
                ],
                actorMemberId: "parent-1"
            )
        }
    }

    @Test("validator rejects invalid status payload")
    @MainActor func validatorRejectsInvalidStatus() async {
        await expectMutationError("Choose a valid Todo status before saving changes.") {
            try TodoUpdateMutationValidator.validateBatchUpdate(
                familyId: "family-1",
                updates: [
                    (todoId: "todo-1", fields: ["status": "not-a-status"])
                ],
                actorMemberId: "parent-1"
            )
        }
    }

    @Test("validator rejects lifecycle payloads missing previous status")
    @MainActor func validatorRejectsLifecyclePayloadsMissingPreviousStatus() async {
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
                    "status": TodoStatus.archived.rawValue,
                    "pending_purge_at": timestamp.addingTimeInterval(300)
                ],
                "Archived Todos require a recoverable previous status before saving."
            )
        ]

        for testCase in cases {
            await expectMutationError(testCase.message) {
                try TodoUpdateMutationValidator.validateBatchUpdate(
                    familyId: "family-1",
                    updates: [(todoId: "todo-1", fields: testCase.fields)],
                    actorMemberId: "parent-1"
                )
            }
        }
    }

    @Test("toggle status rejects archived status before repository persistence starts")
    @MainActor func toggleStatusRejectsArchivedBeforePersistence() async {
        let repo = TodoRepository()

        await expectMutationError("Choose a pending or completed Todo before saving this status change.") {
            try await repo.toggleTodoStatus(
                familyId: "family-1",
                todoId: "todo-1",
                currentStatus: .archived,
                actorMemberId: "parent-1"
            )
        }

    }

    @Test("FamilyDataStore rejects archived status before repository write")
    @MainActor func familyDataStoreRejectsArchivedStatusBeforeRepositoryWrite() {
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
        store.todos = [makeTodo(status: .archived)]

        store.toggleTodo("todo-1")

        #expect(store.todos[0].status == .archived)
        #expect(store.lastError == "Choose a pending or completed Todo before saving this status change.")
        #expect(repo.toggleCalled == false)
    }

    @Test("validator rejects unsupported shift offset fields")
    @MainActor func validatorRejectsUnsupportedShiftOffset() async {
        await expectMutationError("shiftIntent.relativeOffset uses unsupported schedule fields: hour.") {
            try TodoUpdateMutationValidator.validateBatchUpdate(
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
    }

    @Test("task type validator rejects blank Todo id")
    func taskTypeValidatorRejectsBlankTodoId() async {
        await expectMutationError("Choose a valid Todo before saving changes.") {
            try TodoUpdateMutationValidator.validateTaskTypeUpdate(
                familyId: "family-1",
                updates: [(todoId: " ", taskType: .hardLegalDeadline)],
                actorMemberId: "parent-1"
            )
        }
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
