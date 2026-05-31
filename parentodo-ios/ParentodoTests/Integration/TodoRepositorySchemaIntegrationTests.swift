import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - TodoRepository Schema/Atomicity Integration Tests (Firebase Emulator)

@Suite("TodoRepository Schema Integration", .serialized, .tags(.integration))
struct TodoRepositorySchemaIntegrationTests {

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
        let familyId = "integ-schema-\(UUID().uuidString.prefix(8))"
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
    private func seedMember(familyId: String, name: String, gender: String) async throws -> String {
        let ref = UserRepository.firestoreDB.collection("family")
            .document(familyId).collection("members").document()
        try await ref.setData([
            "name": name,
            "role": "child",
            "gender": gender,
            "is_born": true,
            "birth_date": Timestamp(date: Date(timeIntervalSince1970: 1_640_000_000)),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return ref.documentID
    }

    private func makeGuide(itemCount: Int = 2) -> Guide {
        let items = (1...itemCount).map { index in
            GuideItem(
                id: "schema-item-\(index)",
                title: "Schema Todo \(index)",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(month: index),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: index,
                taskType: .preEventCountdown
            )
        }
        return Guide(
            id: "schema-guide-\(UUID().uuidString.prefix(6))",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Schema Guide",
            subtitle: "For schema integration tests",
            icon: "checkmark",
            items: items
        )
    }

    private func assertActiveStatus(_ data: [String: Any]) throws {
        let raw = try #require(data["status"] as? String)
        #expect(TodoStatus(rawValue: raw)?.isActive == true)
    }

    private func assertServerTimestamps(_ data: [String: Any]) {
        #expect(data["created_at"] is Timestamp)
        #expect(data["updated_at"] is Timestamp)
    }

    private func assertCustomTodoDocument(_ data: [String: Any]) throws {
        #expect(data["title"] as? String == "Bring documents")
        #expect(data["guide_id"] is NSNull)
        #expect(data["source_guide_item_id"] is NSNull)
        #expect(data["schedule_rule"] is NSNull)
        #expect(data["task_type"] is NSNull)
        #expect(data["user_delta_days"] == nil)
        #expect(data["sort_order"] as? Int == Int.max)
        #expect(data["window_start"] as? String == "2026-05-01")
        #expect(data["window_end"] as? String == "2026-05-01")
        #expect(data["precision"] as? String == Precision.day.rawValue)
        #expect(data["due_at"] is Timestamp)
        try assertActiveStatus(data)
        assertServerTimestamps(data)
    }

    private func assertCustomTodoProjection(_ todo: Todo, dueAt: Date) throws {
        #expect(todo.guideId == nil)
        #expect(todo.guideItemId == nil)
        #expect(todo.scheduleRule == nil)
        #expect(todo.taskType == nil)
        #expect(todo.subjectKind == .member)
        try todo.persistenceContract.validatePersistence()
        #expect(abs((todo.dueAt ?? .distantPast).timeIntervalSince(dueAt)) < 1)
    }

    // MARK: - Guide schema projection

    @Test("createFromGuide persists schema links and readable projection contract")
    @MainActor func createFromGuideSchemaContract() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Min", gender: "Girl")
        let guide = makeGuide()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let db = UserRepository.firestoreDB
        let subscriptionDoc = try #require(try await db.collection("family").document(familyId)
            .collection("guideSubscriptions").getDocuments().documents.first)
        let todoDocs = try await db.collection("family").document(familyId)
            .collection("todos").order(by: "sort_order").getDocuments()
        #expect(todoDocs.documents.count == guide.items.count)

        try zip(todoDocs.documents, guide.items).forEach { doc, item in
            let data = doc.data()
            #expect(data["guide_id"] as? String == subscriptionDoc.documentID)
            #expect(data["subscription_id"] as? String == subscriptionDoc.documentID)
            #expect(data["source_guide_item_id"] as? String == item.id)
            #expect(data["subject_member_id"] as? String == memberId)
            #expect(data["assigned_member_id"] == nil)
            #expect(data["sort_order"] as? Int == item.sortOrder)
            #expect(data["schedule_rule"] is [String: Any])
            #expect(data["task_type"] as? String == item.taskType?.rawValue)
            try assertActiveStatus(data)
            assertServerTimestamps(data)
        }

        for todo in try await repo.fetchTodos(familyId: familyId) {
            #expect(todo.guideId == subscriptionDoc.documentID)
            #expect(todo.subscriptionId == subscriptionDoc.documentID)
            #expect(todo.subjectKind == .member)
            try todo.persistenceContract.validatePersistence()
            #expect(todo.activitySnapshot.subjectMemberId == memberId)
            #expect(todo.activitySnapshot.status.isActive)
        }
    }

    // MARK: - Custom todo schema projection

    @Test("createCustomTodos persists manual pinned todos with schema contract")
    @MainActor func createCustomTodosSchemaContract() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let firstMemberId = try await seedMember(familyId: familyId, name: "Ara", gender: "Girl")
        let secondMemberId = try await seedMember(familyId: familyId, name: "Jun", gender: "Boy")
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

        let snapshot = try await UserRepository.firestoreDB.collection("family")
            .document(familyId).collection("todos").order(by: "subject_member_id").getDocuments()
        #expect(snapshot.documents.count == 2)
        #expect(Set(snapshot.documents.compactMap { $0.data()["subject_member_id"] as? String }) == Set([
            firstMemberId,
            secondMemberId
        ]))

        try snapshot.documents.forEach { try assertCustomTodoDocument($0.data()) }

        for todo in try await repo.fetchTodos(familyId: familyId) {
            try assertCustomTodoProjection(todo, dueAt: dueAt)
        }
    }

    // MARK: - Atomic batch failure behavior

    @Test("batchUpdateTodos leaves all documents unchanged when one update is invalid")
    @MainActor func batchUpdateAtomicFailure() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", gender: "Boy")
        let guide = makeGuide()
        try await repo.createFromGuide(familyId: familyId, guide: guide, memberId: memberId, anchorDate: Date())

        let validTodo = try #require(try await repo.fetchTodos(familyId: familyId).first)
        do {
            try await repo.batchUpdateTodos(familyId: familyId, updates: [
                (todoId: validTodo.id, fields: ["window_start": "2040-01-01", "sort_order": 99]),
                (todoId: "missing-\(UUID().uuidString)", fields: ["window_start": "2040-02-01"])
            ])
            Issue.record("Expected batch update to fail for a missing todo document")
        } catch {}

        let reloaded = try #require(try await repo.fetchTodos(familyId: familyId).first { $0.id == validTodo.id })
        #expect(reloaded.windowStart == validTodo.windowStart)
        #expect(reloaded.sortOrder == validTodo.sortOrder)
    }

    @Test("updateTaskTypes leaves all documents unchanged when one update is invalid")
    @MainActor func updateTaskTypesAtomicFailure() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", gender: "Girl")
        let guide = makeGuide()
        try await repo.createFromGuide(familyId: familyId, guide: guide, memberId: memberId, anchorDate: Date())

        let validTodo = try #require(try await repo.fetchTodos(familyId: familyId).first)
        do {
            try await repo.updateTaskTypes(familyId: familyId, updates: [
                (todoId: validTodo.id, taskType: .hardLegalDeadline),
                (todoId: "missing-\(UUID().uuidString)", taskType: .annualCalendarEvent)
            ])
            Issue.record("Expected task-type batch update to fail for a missing todo document")
        } catch {}

        let reloaded = try #require(try await repo.fetchTodos(familyId: familyId).first { $0.id == validTodo.id })
        #expect(reloaded.taskType == validTodo.taskType)
    }
}

// MARK: - Skip helper

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
