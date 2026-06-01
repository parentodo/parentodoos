import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

@Suite("TodoRepository mutation contract", .serialized, .tags(.integration))
struct TodoRepositoryMutationContractTests {
    private let legacyMutationKeys = ["assigned_member_id", "guide_item_id", "user_delta_days"]

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("create mutations write audit actors and omit legacy fields")
    @MainActor func createMutationsWriteAuditActorsWithoutLegacyFields() async throws {
        let repo = TodoRepository()
        configureGuideCreation(repo)
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId)
        let guide = makeGuide()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let guideTodo = try #require(try await todoDocuments(familyId: familyId).first)
        try assertTodoMutationContract(
            guideTodo.data(),
            updatedBy: memberId,
            completedBy: nil
        )

        try await repo.createCustomTodos(
            familyId: familyId,
            title: "Manual audit Todo",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-actor"
        )

        let customTodo = try #require(
            try await todoDocuments(familyId: familyId)
                .first { $0.data()["title"] as? String == "Manual audit Todo" }
        )
        try assertTodoMutationContract(
            customTodo.data(),
            updatedBy: "parent-actor",
            completedBy: nil
        )
    }

    @Test("status and batch mutations write and clear completion actors")
    @MainActor func statusAndBatchMutationsWriteAuditActorsWithoutLegacyFields() async throws {
        let repo = TodoRepository()
        configureGuideCreation(repo)
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId)
        try await repo.createFromGuide(
            familyId: familyId,
            guide: makeGuide(itemCount: 2),
            memberId: memberId,
            anchorDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let initialTodos = try await repo.fetchTodos(familyId: familyId)
        let completionTodo = try #require(initialTodos.first)
        try await repo.toggleTodoStatus(
            familyId: familyId,
            todoId: completionTodo.id,
            currentStatus: .pending,
            actorMemberId: "parent-actor"
        )

        var completedData = try await todoData(familyId: familyId, todoId: completionTodo.id)
        try assertTodoMutationContract(
            completedData,
            updatedBy: "parent-actor",
            completedBy: "parent-actor"
        )
        #expect(completedData["completed_at"] is Timestamp)

        try await repo.toggleTodoStatus(
            familyId: familyId,
            todoId: completionTodo.id,
            currentStatus: .done,
            actorMemberId: "parent-actor"
        )

        completedData = try await todoData(familyId: familyId, todoId: completionTodo.id)
        try assertTodoMutationContract(
            completedData,
            updatedBy: "parent-actor",
            completedBy: nil
        )
        #expect(completedData["completed_at"] is NSNull)

        let batchTodo = try #require(initialTodos.dropFirst().first)
        try await repo.batchUpdateTodos(
            familyId: familyId,
            updates: [(todoId: batchTodo.id, fields: ["status": TodoStatus.skipped.rawValue])],
            actorMemberId: "batch-actor"
        )

        let skippedData = try await todoData(familyId: familyId, todoId: batchTodo.id)
        try assertTodoMutationContract(
            skippedData,
            updatedBy: "batch-actor",
            completedBy: nil
        )
        #expect(skippedData["completed_at"] is NSNull)
    }

    @Test("maintenance and lifecycle mutations write update actors")
    @MainActor func maintenanceAndLifecycleMutationsWriteAuditActorsWithoutLegacyFields() async throws {
        let repo = TodoRepository()
        configureGuideCreation(repo)
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId)
        try await repo.createFromGuide(
            familyId: familyId,
            guide: makeGuide(),
            memberId: memberId,
            anchorDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let todos = try await repo.fetchTodos(familyId: familyId)
        let taskTypeTodo = try #require(todos.first)
        try await repo.updateTaskTypes(
            familyId: familyId,
            updates: [(todoId: taskTypeTodo.id, taskType: .hardLegalDeadline)],
            actorMemberId: "migration-actor"
        )

        var taskTypeData = try await todoData(familyId: familyId, todoId: taskTypeTodo.id)
        try assertTodoMutationContract(
            taskTypeData,
            updatedBy: "migration-actor",
            completedBy: nil
        )
        #expect(taskTypeData["task_type"] as? String == TaskType.hardLegalDeadline.rawValue)

        try await repo.softDeleteTodo(
            familyId: familyId,
            todoId: taskTypeTodo.id,
            actorMemberId: "delete-actor"
        )

        taskTypeData = try await todoData(familyId: familyId, todoId: taskTypeTodo.id)
        try assertTodoMutationContract(
            taskTypeData,
            updatedBy: "delete-actor",
            completedBy: nil
        )
        #expect(taskTypeData["status"] as? String == TodoStatus.deleted.rawValue)
        #expect(taskTypeData["deleted_at"] is Timestamp)
        #expect(taskTypeData["pending_purge_at"] is Timestamp)
    }

    @Test("repository mutations reject missing actor before save")
    @MainActor func mutationsRejectMissingActorBeforeSave() async throws {
        let repo = TodoRepository()
        await #expect(throws: (any Error).self) {
            try await repo.updateTaskTypes(
                familyId: "family-id",
                updates: [(todoId: "todo-id", taskType: .hardLegalDeadline)],
                actorMemberId: " "
            )
        }
    }

    @MainActor
    private func seedFamily() async throws -> String {
        let familyId = "integ-mutation-\(UUID().uuidString.prefix(8))"
        try await UserRepository.firestoreDB.collection("family").document(familyId).setData([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return familyId
    }

    @MainActor
    private func seedMember(familyId: String) async throws -> String {
        let ref = UserRepository.firestoreDB.collection("family")
            .document(familyId).collection("members").document()
        try await ref.setData([
            "name": "Test child",
            "role": MemberRole.child.rawValue,
            "gender": "unknown",
            "is_born": true,
            "birth_date": Timestamp(date: Date(timeIntervalSince1970: 1_640_000_000)),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return ref.documentID
    }

    private func makeGuide(itemCount: Int = 1) -> Guide {
        let items = (1...itemCount).map { index in
            GuideItem(
                id: "mutation-item-\(index)",
                title: "Mutation Todo \(index)",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(month: index),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: index,
                taskType: .preEventCountdown
            )
        }
        return Guide(
            id: "mutation-guide-\(UUID().uuidString.prefix(6))",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Mutation Guide",
            subtitle: "For mutation contract tests",
            icon: "checkmark",
            items: items
        )
    }

    @MainActor
    private func configureGuideCreation(_ repo: TodoRepository) {
        repo.guideCreationTodayProvider = {
            Date(timeIntervalSince1970: 1_700_000_000)
        }
    }

    @MainActor
    private func todoDocuments(familyId: String) async throws -> [QueryDocumentSnapshot] {
        try await UserRepository.firestoreDB.collection("family")
            .document(familyId).collection("todos").getDocuments().documents
    }

    @MainActor
    private func todoData(familyId: String, todoId: String) async throws -> [String: Any] {
        let snapshot = try await UserRepository.firestoreDB.collection("family")
            .document(familyId).collection("todos").document(todoId).getDocument()
        return try #require(snapshot.data())
    }

    private func assertTodoMutationContract(
        _ data: [String: Any],
        updatedBy: String,
        completedBy: String?
    ) throws {
        #expect(data["updated_by"] as? String == updatedBy)
        if let completedBy {
            #expect(data["completed_by"] as? String == completedBy)
        } else {
            #expect(data["completed_by"] is NSNull)
        }
        for key in legacyMutationKeys {
            #expect(data[key] == nil, "Unexpected legacy Todo field: \(key)")
        }
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable - skipping integration tests"
}
