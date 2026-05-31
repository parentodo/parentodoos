import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - TodoRepository Integration Tests (Firebase Emulator)

@Suite("TodoRepository Integration", .serialized, .tags(.integration))
struct TodoRepositoryIntegrationTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    // MARK: - Helpers

    @MainActor
    private func seedFamily() async throws -> String {
        let familyId = "integ-todo-\(UUID().uuidString.prefix(8))"
        let db = UserRepository.firestoreDB
        try await db.collection("family").document(familyId).setData([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return familyId
    }

    @MainActor
    private func seedMember(familyId: String, name: String, role: String, gender: String) async throws -> String {
        let db = UserRepository.firestoreDB
        let ref = db.collection("family").document(familyId).collection("members").document()
        try await ref.setData([
            "name": name,
            "role": role,
            "gender": gender,
            "is_born": true,
            "birth_date": Timestamp(date: Date(timeIntervalSince1970: 1_640_000_000)),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return ref.documentID
    }

    private func makeTestGuide(itemCount: Int = 2) -> Guide {
        let items = (1...itemCount).map { i in
            GuideItem(
                id: "item-\(i)",
                title: "Test Todo \(i)",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(month: i),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: i,
                taskType: .preEventCountdown
            )
        }
        return Guide(
            id: "test-guide-\(UUID().uuidString.prefix(6))",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Test Guide",
            subtitle: "For integration tests",
            icon: "checkmark",
            items: items
        )
    }

    // MARK: - createFromGuide

    @Test("createFromGuide creates guide + todo documents atomically")
    @MainActor func createFromGuideBasic() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Yu", role: "child", gender: "Boy")
        let guide = makeTestGuide(itemCount: 3)

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: Date()
        )

        let db = UserRepository.firestoreDB

        // Guide document created
        let guidesSnap = try await db.collection("family").document(familyId)
            .collection("guides").getDocuments()
        #expect(guidesSnap.documents.count == 1)
        let guideData = guidesSnap.documents.first?.data()
        #expect(guideData?["source_guide_id"] as? String == guide.id)
        #expect(guideData?["anchor_type"] as? String == "birth_date")
        #expect((guideData?["assigned_member_ids"] as? [String])?.first == memberId)

        // Todo documents created
        let todosSnap = try await db.collection("family").document(familyId)
            .collection("todos").getDocuments()
        #expect(todosSnap.documents.count == 3)

        // Verify todo fields
        let firstTodo = todosSnap.documents.first { doc in
            (doc.data()["sort_order"] as? Int) == 1
        }
        let todoData = firstTodo?.data()
        #expect(todoData?["title"] as? String == "Test Todo 1")
        #expect(todoData?["assigned_member_id"] as? String == memberId)
        #expect(todoData?["status"] as? String == "open")
        #expect(todoData?["user_delta_days"] as? Int == 0)
        #expect(todoData?["window_start"] is String)
        #expect(todoData?["window_end"] is String)
        #expect(todoData?["precision"] is String)
    }

    @Test("createFromGuide persists schema links and readable projection contract")
    @MainActor func createFromGuideSchemaContract() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Min", role: "child", gender: "Girl")
        let guide = makeTestGuide(itemCount: 2)

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let db = UserRepository.firestoreDB
        let guideDoc = try #require(try await db.collection("family").document(familyId)
            .collection("guides").getDocuments().documents.first)
        let todoDocs = try await db.collection("family").document(familyId)
            .collection("todos").order(by: "sort_order").getDocuments()
        #expect(todoDocs.documents.count == 2)

        for (index, doc) in todoDocs.documents.enumerated() {
            let data = doc.data()
            let item = guide.items[index]
            #expect(data["guide_id"] as? String == guideDoc.documentID)
            #expect(data["guide_item_id"] as? String == item.id)
            #expect(data["assigned_member_id"] as? String == memberId)
            #expect(data["sort_order"] as? Int == item.sortOrder)
            #expect(data["schedule_rule"] is [String: Any])
            #expect(data["task_type"] as? String == item.taskType?.rawValue)
            let statusRaw = try #require(data["status"] as? String)
            #expect(TodoStatus(rawValue: statusRaw)?.isActive == true)
            #expect(data["created_at"] is Timestamp)
            #expect(data["updated_at"] is Timestamp)
        }

        let todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.count == 2)
        for todo in todos {
            #expect(todo.guideId == guideDoc.documentID)
            #expect(todo.assignedMemberId == memberId)
            #expect(todo.subjectKind == .member)
            try todo.persistenceContract.validatePersistence()
            #expect(todo.activitySnapshot.subjectKind == .member)
            #expect(todo.activitySnapshot.subjectMemberId == memberId)
            #expect(todo.activitySnapshot.status.isActive)
        }
    }

    // MARK: - createCustomTodos

    @Test("createCustomTodos persists manual pinned todos with schema contract")
    @MainActor func createCustomTodosSchemaContract() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let firstMemberId = try await seedMember(
            familyId: familyId,
            name: "Ara",
            role: "child",
            gender: "Girl"
        )
        let secondMemberId = try await seedMember(
            familyId: familyId,
            name: "Jun",
            role: "child",
            gender: "Boy"
        )
        let dueAt = Date(timeIntervalSince1970: 1_710_000_000)

        try await repo.createCustomTodos(
            familyId: familyId,
            title: "Bring documents",
            memberIds: [firstMemberId, secondMemberId],
            guideId: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: dueAt
        )

        let db = UserRepository.firestoreDB
        let snapshot = try await db.collection("family").document(familyId)
            .collection("todos").order(by: "assigned_member_id").getDocuments()
        #expect(snapshot.documents.count == 2)
        #expect(Set(snapshot.documents.compactMap { $0.data()["assigned_member_id"] as? String }) == Set([
            firstMemberId,
            secondMemberId
        ]))

        for doc in snapshot.documents {
            let data = doc.data()
            #expect(data["title"] as? String == "Bring documents")
            #expect(data["guide_id"] is NSNull)
            #expect(data["guide_item_id"] is NSNull)
            #expect(data["schedule_rule"] is NSNull)
            #expect(data["task_type"] is NSNull)
            #expect(data["user_delta_days"] as? Int == 0)
            #expect(data["sort_order"] as? Int == Int.max)
            #expect(data["window_start"] as? String == "2026-05-01")
            #expect(data["window_end"] as? String == "2026-05-01")
            #expect(data["precision"] as? String == Precision.day.rawValue)
            let statusRaw = try #require(data["status"] as? String)
            #expect(TodoStatus(rawValue: statusRaw)?.isActive == true)
            #expect(data["due_at"] is Timestamp)
            #expect(data["created_at"] is Timestamp)
            #expect(data["updated_at"] is Timestamp)
        }

        let todos = try await repo.fetchTodos(familyId: familyId)
        for todo in todos {
            #expect(todo.guideId == nil)
            #expect(todo.guideItemId == nil)
            #expect(todo.scheduleRule == nil)
            #expect(todo.taskType == nil)
            #expect(todo.subjectKind == .member)
            try todo.persistenceContract.validatePersistence()
            #expect(abs((todo.dueAt ?? .distantPast).timeIntervalSince(dueAt)) < 1)
        }
    }

    // MARK: - fetchTodos

    @Test("fetchTodos returns todos ordered by window_start")
    @MainActor func fetchTodosOrdered() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Aki", role: "child", gender: "Girl")
        let guide = makeTestGuide(itemCount: 3)

        try await repo.createFromGuide(
            familyId: familyId, guide: guide,
            memberId: memberId, anchorDate: Date()
        )

        let todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.count == 3)

        // Verify ordering: window_start should be non-decreasing
        for i in 1..<todos.count {
            #expect(todos[i].windowStart >= todos[i - 1].windowStart)
        }

        // Verify fields parsed correctly
        let first = todos.first!
        #expect(!first.id.isEmpty)
        #expect(first.status == .open)
        #expect(first.assignedMemberId == memberId)
    }

    @Test("fetchTodos returns empty for family with no todos")
    @MainActor func fetchTodosEmpty() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.isEmpty)
    }

    // MARK: - fetchGuides

    @Test("fetchGuides returns created guide records")
    @MainActor func fetchGuidesBasic() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Test", role: "child", gender: "Boy")
        let guide = makeTestGuide()

        try await repo.createFromGuide(
            familyId: familyId, guide: guide,
            memberId: memberId, anchorDate: Date()
        )

        let guides = try await repo.fetchGuides(familyId: familyId)
        #expect(guides.count == 1)
        #expect(guides.first?.sourceGuideId == guide.id)
        #expect(guides.first?.anchorType == .birthDate)
        #expect(guides.first?.assignedMemberIds == [memberId])
    }

    // MARK: - toggleTodoStatus

    @Test("toggleTodoStatus flips open to done and back")
    @MainActor func toggleTodoStatusRoundTrip() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", role: "child", gender: "Boy")
        let guide = makeTestGuide(itemCount: 1)

        try await repo.createFromGuide(
            familyId: familyId, guide: guide,
            memberId: memberId, anchorDate: Date()
        )

        var todos = try await repo.fetchTodos(familyId: familyId)
        let todoId = todos.first!.id
        #expect(todos.first!.status == .open)

        // Toggle open → done
        try await repo.toggleTodoStatus(familyId: familyId, todoId: todoId, currentStatus: .open)
        todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.first!.status == .done)
        #expect(todos.first!.completedAt != nil)

        // Toggle done → open
        try await repo.toggleTodoStatus(familyId: familyId, todoId: todoId, currentStatus: .done)
        todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.first!.status == .open)
        #expect(todos.first!.completedAt == nil)
    }

    // MARK: - softDeleteTodo

    @Test("softDeleteTodo sets status to deleted")
    @MainActor func softDeleteTodoBasic() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", role: "child", gender: "Girl")
        let guide = makeTestGuide(itemCount: 1)

        try await repo.createFromGuide(
            familyId: familyId, guide: guide,
            memberId: memberId, anchorDate: Date()
        )

        let todos = try await repo.fetchTodos(familyId: familyId)
        let todoId = todos.first!.id

        try await repo.softDeleteTodo(familyId: familyId, todoId: todoId)

        let updated = try await repo.fetchTodos(familyId: familyId)
        #expect(updated.first!.status == .deleted)
    }

    // MARK: - batchUpdateTodos

    @Test("batchUpdateTodos updates multiple todos atomically")
    @MainActor func batchUpdateBasic() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", role: "child", gender: "Boy")
        let guide = makeTestGuide(itemCount: 3)

        try await repo.createFromGuide(
            familyId: familyId, guide: guide,
            memberId: memberId, anchorDate: Date()
        )

        let todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.count == 3)

        // Update window_start and sort_order for first two
        let updates: [(todoId: String, fields: [String: Any])] = [
            (todoId: todos[0].id, fields: ["window_start": "2030-01-01", "sort_order": 10]),
            (todoId: todos[1].id, fields: ["window_start": "2030-06-01", "sort_order": 20])
        ]

        try await repo.batchUpdateTodos(familyId: familyId, updates: updates)

        let refreshed = try await repo.fetchTodos(familyId: familyId)
        let updated0 = refreshed.first { $0.id == todos[0].id }
        let updated1 = refreshed.first { $0.id == todos[1].id }
        #expect(updated0?.windowStart == "2030-01-01")
        #expect(updated0?.sortOrder == 10)
        #expect(updated1?.windowStart == "2030-06-01")
        #expect(updated1?.sortOrder == 20)
    }

    @Test("batchUpdateTodos leaves all documents unchanged when one update is invalid")
    @MainActor func batchUpdateAtomicFailure() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", role: "child", gender: "Boy")
        let guide = makeTestGuide(itemCount: 2)

        try await repo.createFromGuide(
            familyId: familyId, guide: guide, memberId: memberId, anchorDate: Date()
        )

        let original = try await repo.fetchTodos(familyId: familyId)
        let validTodo = try #require(original.first)
        let missingTodoId = "missing-\(UUID().uuidString)"

        do {
            try await repo.batchUpdateTodos(familyId: familyId, updates: [
                (todoId: validTodo.id, fields: ["window_start": "2040-01-01", "sort_order": 99]),
                (todoId: missingTodoId, fields: ["window_start": "2040-02-01", "sort_order": 100])
            ])
            Issue.record("Expected batch update to fail for a missing todo document")
        } catch {
            // Expected: Firestore commits batched writes atomically.
        }

        let unchanged = try await repo.fetchTodos(familyId: familyId)
        let reloaded = try #require(unchanged.first { $0.id == validTodo.id })
        #expect(reloaded.windowStart == validTodo.windowStart)
        #expect(reloaded.sortOrder == validTodo.sortOrder)
    }

    @Test("updateTaskTypes leaves all documents unchanged when one update is invalid")
    @MainActor func updateTaskTypesAtomicFailure() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", role: "child", gender: "Girl")
        let guide = makeTestGuide(itemCount: 2)

        try await repo.createFromGuide(
            familyId: familyId, guide: guide, memberId: memberId, anchorDate: Date()
        )

        let original = try await repo.fetchTodos(familyId: familyId)
        let validTodo = try #require(original.first)
        let originalTaskType = validTodo.taskType
        let missingTodoId = "missing-\(UUID().uuidString)"

        do {
            try await repo.updateTaskTypes(familyId: familyId, updates: [
                (todoId: validTodo.id, taskType: .hardLegalDeadline),
                (todoId: missingTodoId, taskType: .annualCalendarEvent)
            ])
            Issue.record("Expected task-type batch update to fail for a missing todo document")
        } catch {
            // Expected: Firestore commits batched writes atomically.
        }

        let unchanged = try await repo.fetchTodos(familyId: familyId)
        let reloaded = try #require(unchanged.first { $0.id == validTodo.id })
        #expect(reloaded.taskType == originalTaskType)
    }

    // MARK: - fetchMembers

    @Test("fetchMembers returns seeded members with correct fields")
    @MainActor func fetchMembersBasic() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        _ = try await seedMember(familyId: familyId, name: "Mom", role: "parent", gender: "female")
        _ = try await seedMember(familyId: familyId, name: "Sora", role: "child", gender: "Boy")

        let members = try await repo.fetchMembers(familyId: familyId)
        #expect(members.count == 2)

        let parent = members.first { $0.role == "parent" }
        #expect(parent?.name == "Mom")
        #expect(parent?.gender == "female")
        #expect(parent?.isParent == true)
        #expect(parent?.isChild == false)

        let child = members.first { $0.role == "child" }
        #expect(child?.name == "Sora")
        #expect(child?.isChild == true)
    }
}

// MARK: - Skip helper

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
