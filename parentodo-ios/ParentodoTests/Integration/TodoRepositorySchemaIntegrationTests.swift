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
    private func seedMember(
        familyId: String,
        name: String,
        gender: String,
        role: String = MemberRole.child.rawValue
    ) async throws -> String {
        let ref = UserRepository.firestoreDB.collection("family")
            .document(familyId).collection("members").document()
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

    private func futureAnchorDate() -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.year = 2030
        components.month = 1
        components.day = 1
        components.hour = 12
        return components.date!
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
            anchorDate: futureAnchorDate()
        )

        let db = UserRepository.firestoreDB
        let subscriptionDoc = try #require(try await db.collection("family").document(familyId)
            .collection("guideSubscriptions").getDocuments().documents.first)
        let todoDocs = try await db.collection("family").document(familyId)
            .collection("todos").order(by: "sort_order").getDocuments()
        #expect(todoDocs.documents.count == guide.items.count)

        try zip(todoDocs.documents, guide.items).forEach { doc, item in
            let data = doc.data()
            #expect(data["guide_id"] as? String == guide.id)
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
            #expect(todo.guideId == guide.id)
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
            dueAt: dueAt,
            actorMemberId: "parent-actor"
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

    @Test("createCustomTodos persists member, family, undetermined, and extended subjects")
    @MainActor func createCustomTodosSubjectContract() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let childId = try await seedMember(familyId: familyId, name: "Ara", gender: "Girl")
        let extendedId = try await seedMember(
            familyId: familyId,
            name: "Grandma",
            gender: "unknown",
            role: MemberRole.extended.rawValue
        )

        try await repo.createCustomTodos(
            familyId: familyId,
            title: "Member subject",
            memberIds: [childId],
            subjectKind: .member,
            guideId: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-actor"
        )
        try await repo.createCustomTodos(
            familyId: familyId,
            title: "Family subject",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-05-02",
            windowEnd: "2026-05-02",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-actor"
        )
        try await repo.createCustomTodos(
            familyId: familyId,
            title: "Undetermined subject",
            memberIds: [],
            subjectKind: .undetermined,
            guideId: nil,
            windowStart: "2026-05-03",
            windowEnd: "2026-05-03",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-actor"
        )
        try await repo.createCustomTodos(
            familyId: familyId,
            title: "Extended subject",
            memberIds: [extendedId],
            subjectKind: .member,
            guideId: nil,
            windowStart: "2026-05-04",
            windowEnd: "2026-05-04",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-actor"
        )

        let todos = try await repo.fetchTodos(familyId: familyId)
        let byTitle = Dictionary(uniqueKeysWithValues: todos.map { ($0.title, $0) })

        #expect(byTitle["Member subject"]?.subjectKind == .member)
        #expect(byTitle["Member subject"]?.subjectMemberId == childId)
        #expect(byTitle["Family subject"]?.subjectKind == .family)
        #expect(byTitle["Family subject"]?.subjectMemberId == nil)
        #expect(byTitle["Undetermined subject"]?.subjectKind == .undetermined)
        #expect(byTitle["Undetermined subject"]?.subjectMemberId == nil)
        #expect(byTitle["Extended subject"]?.subjectKind == .member)
        #expect(byTitle["Extended subject"]?.subjectMemberId == extendedId)
    }

    @Test("createCustomTodos rejects member subject without member ids")
    @MainActor func createCustomTodosRejectsMemberSubjectWithoutIds() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()

        await #expect(throws: (any Error).self) {
            try await repo.createCustomTodos(
                familyId: familyId,
                title: "Invalid member subject",
                memberIds: [],
                subjectKind: .member,
                guideId: nil,
                windowStart: "2026-05-01",
                windowEnd: "2026-05-01",
                precision: .day,
                dueAt: nil,
                actorMemberId: "parent-actor"
            )
        }
    }

    // MARK: - Atomic batch failure behavior

    @Test("batchUpdateTodos rejects invalid payloads before writing")
    @MainActor func batchUpdateRejectsInvalidPayloadBeforeWriting() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", gender: "Boy")
        let guide = makeGuide()
        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: futureAnchorDate()
        )

        let validTodo = try #require(try await repo.fetchTodos(familyId: familyId).first)
        let mutationRepo = TodoRepository()
        do {
            try await mutationRepo.batchUpdateTodos(familyId: familyId, updates: [
                (todoId: validTodo.id, fields: ["window_start": "2040-01-01", "sort_order": 99]),
                (todoId: "", fields: ["window_start": "2040-02-01"])
            ], actorMemberId: "parent-actor")
            Issue.record("Expected batch update to fail before Firestore writes start")
        } catch {}

        let reloaded = try #require(try await repo.fetchTodos(familyId: familyId).first { $0.id == validTodo.id })
        #expect(reloaded.windowStart == validTodo.windowStart)
        #expect(reloaded.sortOrder == validTodo.sortOrder)
        #expect(mutationRepo.mutationPersistenceStartedForTesting == false)
    }

    @Test("updateTaskTypes rejects invalid payloads before writing")
    @MainActor func updateTaskTypesRejectsInvalidPayloadBeforeWriting() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", gender: "Girl")
        let guide = makeGuide()
        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: futureAnchorDate()
        )

        let validTodo = try #require(try await repo.fetchTodos(familyId: familyId).first)
        let mutationRepo = TodoRepository()
        do {
            try await mutationRepo.updateTaskTypes(familyId: familyId, updates: [
                (todoId: validTodo.id, taskType: .hardLegalDeadline),
                (todoId: "", taskType: .annualCalendarEvent)
            ], actorMemberId: "parent-actor")
            Issue.record("Expected task-type batch update to fail before Firestore writes start")
        } catch {}

        let reloaded = try #require(try await repo.fetchTodos(familyId: familyId).first { $0.id == validTodo.id })
        #expect(reloaded.taskType == validTodo.taskType)
        #expect(mutationRepo.mutationPersistenceStartedForTesting == false)
    }
}

// MARK: - Skip helper

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
