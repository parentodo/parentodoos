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
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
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

        // GuideSubscription document created as the authoritative lifecycle unit.
        let subscriptionSnap = try await db.collection("family").document(familyId)
            .collection("guideSubscriptions").getDocuments()
        #expect(subscriptionSnap.documents.count == 1)
        let subscriptionDoc = try #require(subscriptionSnap.documents.first)
        let subscriptionData = subscriptionDoc.data()
        #expect(subscriptionData["guide_id"] as? String == guide.id)
        #expect(subscriptionData["guide_document_id"] as? String == subscriptionDoc.documentID)
        #expect(subscriptionData["subject_member_id"] as? String == memberId)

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
        #expect(todoData?["guide_id"] as? String == subscriptionDoc.documentID)
        #expect(todoData?["subscription_id"] as? String == subscriptionDoc.documentID)
        #expect(todoData?["subject_member_id"] as? String == memberId)
        #expect(todoData?["assigned_member_id"] == nil)
        #expect(todoData?["status"] as? String == "pending")
        #expect(todoData?["user_delta_days"] == nil)
        #expect(todoData?["window_start"] is String)
        #expect(todoData?["window_end"] is String)
        #expect(todoData?["precision"] is String)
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
        #expect(first.status == .pending)
        #expect(first.subjectMemberId == memberId)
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

    @Test("toggleTodoStatus flips pending to done and back")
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
        #expect(todos.first!.status == .pending)

        // Toggle pending → done
        try await repo.toggleTodoStatus(familyId: familyId, todoId: todoId, currentStatus: .pending)
        todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.first!.status == .done)
        #expect(todos.first!.completedAt != nil)

        // Toggle done → pending
        try await repo.toggleTodoStatus(familyId: familyId, todoId: todoId, currentStatus: .done)
        todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.first!.status == .pending)
        #expect(todos.first!.completedAt == nil)
    }

    // MARK: - softDeleteTodo

    @Test("softDeleteTodo archives todo")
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
        #expect(updated.first!.status == .archived)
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
