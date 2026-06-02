import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - TodoRepository Integration Tests (Firebase Emulator)

@Suite("TodoRepository Integration", .serialized, .tags(.integration))
// swiftlint:disable:next type_body_length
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

    @MainActor
    // swiftlint:disable:next function_parameter_count
    private func seedTodo(
        familyId: String,
        id: String,
        title: String,
        windowStart: String,
        windowEnd: String,
        status: TodoStatus
    ) async throws {
        let db = UserRepository.firestoreDB
        try await db.collection("family").document(familyId).collection("todos").document(id).setData([
            "title": title,
            "subject_kind": SubjectKind.family.rawValue,
            "subject_member_id": NSNull(),
            "guide_id": NSNull(),
            "source_guide_id": NSNull(),
            "source_guide_item_id": NSNull(),
            "subscription_id": NSNull(),
            "guide_version": NSNull(),
            "anchor_ref": NSNull(),
            "anchor_offset": NSNull(),
            "schedule_rule": NSNull(),
            "shift_intent": ["kind": "none"],
            "sort_order": Int.max,
            "window_start": windowStart,
            "window_end": windowEnd,
            "precision": Precision.day.rawValue,
            "status": status.rawValue,
            "memo": NSNull(),
            "completed_at": status == .done ? Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)) : NSNull(),
            "completed_by": status == .done ? "parent-actor" : NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": status == .archived ? Timestamp(date: Date(timeIntervalSince1970: 1_700_000_300)) : NSNull(),
            "previous_status": status.isRemoved ? TodoStatus.pending.rawValue : NSNull(),
            "task_type": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": "parent-actor"
        ])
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
        #expect(subscriptionData["guide_document_id"] as? String == guide.id)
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
        #expect(todoData?["guide_id"] as? String == guide.id)
        #expect(todoData?["subscription_id"] as? String == subscriptionDoc.documentID)
        #expect(todoData?["subject_member_id"] as? String == memberId)
        #expect(todoData?["assigned_member_id"] == nil)
        #expect(todoData?["status"] as? String == "pending")
        #expect(todoData?["user_delta_days"] == nil)
        #expect(todoData?["window_start"] is String)
        #expect(todoData?["window_end"] is String)
        #expect(todoData?["precision"] is String)

        let createdActivities = try await activities(familyId: familyId, action: .todoCreated)
        #expect(createdActivities.count == 3)
        #expect(createdActivities.allSatisfy { ($0["before_snapshot"] as? [Any])?.isEmpty == true })
        #expect(createdActivities.allSatisfy { ($0["after_snapshot"] as? [Any])?.count == 1 })
        #expect(createdActivities.allSatisfy { $0["created_by"] as? String == memberId })
        for activity in createdActivities {
            let after = try #require(activity["after_snapshot"] as? [[String: Any]])
            assertTodoActivitySnapshotComplete(try #require(after.first), actorMemberId: memberId)
        }
    }

    @Test("createFromGuide resubscribe reactivates deterministic subscription and creates only gap todos")
    @MainActor func createFromGuideResubscribeGapFillsWithoutDuplicates() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Yu", role: "child", gender: "Boy")
        let guide = makeTestGuide(itemCount: 2)

        try await repo.createFromGuide(familyId: familyId, guide: guide, memberId: memberId, anchorDate: Date())
        let db = UserRepository.firestoreDB
        let familyRef = db.collection("family").document(familyId)
        let beforeDocs = try await familyRef.collection("todos").getDocuments().documents
        let beforeIdsByItem = Dictionary(
            uniqueKeysWithValues: beforeDocs.compactMap { doc -> (String, String)? in
                guard let itemId = doc.data()["source_guide_item_id"] as? String else { return nil }
                return (itemId, doc.documentID)
            }
        )

        let guideRecord = try #require(try await repo.fetchGuides(familyId: familyId).first)
        try await repo.unsubscribeGuide(familyId: familyId, guide: guideRecord)

        let expandedGuide = Guide(
            id: guide.id,
            anchorType: guide.anchorType,
            schoolSystem: guide.schoolSystem,
            title: guide.title,
            subtitle: guide.subtitle,
            icon: guide.icon,
            items: makeTestGuide(itemCount: 3).items
        )
        try await repo.createFromGuide(familyId: familyId, guide: expandedGuide, memberId: memberId, anchorDate: Date())

        let subscriptionDocs = try await familyRef.collection("guideSubscriptions").getDocuments().documents
        #expect(subscriptionDocs.count == 1)
        #expect(subscriptionDocs.first?.data()["unsubscribed_at"] is NSNull)

        let afterDocs = try await familyRef.collection("todos").getDocuments().documents
        #expect(afterDocs.count == 3)
        let itemIds = afterDocs.compactMap { $0.data()["source_guide_item_id"] as? String }.sorted()
        #expect(itemIds == ["item-1", "item-2", "item-3"])
        #expect(afterDocs.first { $0.data()["source_guide_item_id"] as? String == "item-1" }?.documentID == beforeIdsByItem["item-1"])
        #expect(afterDocs.first { $0.data()["source_guide_item_id"] as? String == "item-2" }?.documentID == beforeIdsByItem["item-2"])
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

    @Test("fetchOverduePendingTodos selects pending overdue todos by window_end")
    @MainActor func fetchOverduePendingTodosUsesWindowEndBoundary() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let today = "2026-06-10"
        struct SeedRow {
            let id: String
            let end: String
            let status: TodoStatus
        }
        let fixture = [
            SeedRow(id: "pending-later", end: "2026-06-09", status: .pending),
            SeedRow(id: "pending-earliest", end: "2026-05-15", status: .pending),
            SeedRow(id: "active-long-window", end: today, status: .pending),
            SeedRow(id: "future-pending", end: "2026-06-12", status: .pending),
            SeedRow(id: "done-past", end: "2026-05-20", status: .done),
            SeedRow(id: "skipped-past", end: "2026-05-20", status: .skipped),
            SeedRow(id: "archived-past", end: "2026-05-20", status: .archived),
            SeedRow(id: "archived-purge-past", end: "2026-05-20", status: .archived),
            SeedRow(id: "open-past", end: "2026-05-20", status: .open)
        ]

        for row in fixture {
            try await seedTodo(
                familyId: familyId,
                id: row.id,
                title: row.id,
                windowStart: "2026-05-01",
                windowEnd: row.end,
                status: row.status
            )
        }

        let overdue = try await repo.fetchOverduePendingTodos(familyId: familyId, today: today)

        #expect(overdue.map(\.id) == ["pending-earliest", "pending-later"])
        #expect(overdue.allSatisfy { $0.status == .pending })
        #expect(overdue.allSatisfy { $0.windowEnd < today })
        #expect(!overdue.contains { $0.id == "active-long-window" })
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
        #expect(guides.first?.guideSubscriptions.map(\.subjectMemberId) == [memberId])
    }

    // MARK: - toggleTodoStatus

    @Test("toggleTodoStatus flips pending to done and back")
    @MainActor func toggleTodoStatusRoundTrip() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", role: "child", gender: "Boy")
        let actorMemberId = "parent-actor"
        let guide = makeTestGuide(itemCount: 1)

        try await repo.createFromGuide(
            familyId: familyId, guide: guide,
            memberId: memberId, anchorDate: Date()
        )

        var todos = try await repo.fetchTodos(familyId: familyId)
        let todoId = todos.first!.id
        #expect(todos.first!.status == .pending)

        // Toggle pending → done
        try await repo.toggleTodoStatus(
            familyId: familyId,
            todoId: todoId,
            currentStatus: .pending,
            actorMemberId: actorMemberId
        )
        todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.first!.status == .done)
        #expect(todos.first!.completedAt != nil)
        #expect(todos.first!.updatedBy == actorMemberId)
        #expect(todos.first!.completedBy == actorMemberId)
        try await expectActivity(
            familyId: familyId,
            action: .todoDone,
            beforeStatus: .pending,
            afterStatus: .done,
            actorMemberId: actorMemberId
        )

        // Toggle done → pending
        try await repo.toggleTodoStatus(
            familyId: familyId,
            todoId: todoId,
            currentStatus: .done,
            actorMemberId: actorMemberId
        )
        todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.first!.status == .pending)
        #expect(todos.first!.completedAt == nil)
        #expect(todos.first!.updatedBy == actorMemberId)
        #expect(todos.first!.completedBy == nil)
        try await expectActivity(
            familyId: familyId,
            action: .todoUncompleted,
            beforeStatus: .done,
            afterStatus: .pending,
            actorMemberId: actorMemberId
        )
    }

    @Test("toggleTodoStatus rejects missing actor member id before save")
    @MainActor func toggleTodoStatusRequiresActorMemberId() async throws {
        let repo = TodoRepository()

        await #expect(throws: (any Error).self) {
            try await repo.toggleTodoStatus(
                familyId: "family-id",
                todoId: "todo-id",
                currentStatus: .pending,
                actorMemberId: " "
            )
        }
    }

    // MARK: - softDeleteTodo

    @Test("softDeleteTodo archives todo with purge deadline")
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

        let actorMemberId = "parent-actor"
        try await repo.softDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)

        let updated = try await repo.fetchTodos(familyId: familyId)
        #expect(updated.first!.status == .archived)
        #expect(updated.first!.updatedBy == actorMemberId)
        #expect(updated.first!.deletedAt == nil)
        #expect(updated.first!.pendingPurgeAt != nil)
        #expect(updated.first!.previousStatus == .pending)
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

        // Update schedule windows and sort_order for first two. Keep each
        // persisted window valid because batch updates now validate the
        // materialized todo inside the transaction, not just the partial patch.
        let updates: [(todoId: String, fields: [String: Any])] = [
            (
                todoId: todos[0].id,
                fields: ["window_start": "2030-01-01", "window_end": "2030-01-08", "sort_order": 10]
            ),
            (
                todoId: todos[1].id,
                fields: ["window_start": "2030-06-01", "window_end": "2030-06-08", "sort_order": 20]
            )
        ]

        let actorMemberId = "parent-actor"
        try await repo.batchUpdateTodos(familyId: familyId, updates: updates, actorMemberId: actorMemberId)

        let refreshed = try await repo.fetchTodos(familyId: familyId)
        let updated0 = refreshed.first { $0.id == todos[0].id }
        let updated1 = refreshed.first { $0.id == todos[1].id }
        #expect(updated0?.windowStart == "2030-01-01")
        #expect(updated0?.sortOrder == 10)
        #expect(updated0?.updatedBy == actorMemberId)
        #expect(updated1?.windowStart == "2030-06-01")
        #expect(updated1?.sortOrder == 20)
        #expect(updated1?.updatedBy == actorMemberId)

        let rescheduleActivities = try await activities(familyId: familyId, action: .todoReschedule)
        let activity = try #require(rescheduleActivities.first)
        #expect(activity["created_by"] as? String == actorMemberId)
        let before = try #require(activity["before_snapshot"] as? [[String: Any]])
        let after = try #require(activity["after_snapshot"] as? [[String: Any]])
        assertTodoActivitySnapshotComplete(try #require(before.first))
        assertTodoActivitySnapshotComplete(try #require(after.first), actorMemberId: actorMemberId)
        #expect(before.map { $0["window_start"] as? String } == todos.prefix(2).map(\.windowStart))
        #expect(after.map { $0["window_start"] as? String } == ["2030-01-01", "2030-06-01"])
    }

    @Test("batchUpdateTodos writes skipped and pinned activity snapshots")
    @MainActor func batchUpdateLifecycleActivities() async throws {
        let repo = TodoRepository()
        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId, name: "Kid", role: "child", gender: "Boy")
        let actorMemberId = "parent-actor"
        let guide = makeTestGuide(itemCount: 2)

        try await repo.createFromGuide(
            familyId: familyId, guide: guide, memberId: memberId, anchorDate: Date()
        )

        var todos = try await repo.fetchTodos(familyId: familyId)
        try await repo.batchUpdateTodos(
            familyId: familyId,
            updates: [(todoId: todos[0].id, fields: ["status": TodoStatus.skipped.rawValue])],
            actorMemberId: actorMemberId
        )
        try await expectActivity(
            familyId: familyId,
            action: .todoSkipped,
            beforeStatus: .pending,
            afterStatus: .skipped,
            actorMemberId: actorMemberId
        )

        todos = try await repo.fetchTodos(familyId: familyId)
        let pinnedStart = try #require(Date.fromISODateString("2031-01-01"))
        let pinnedEnd = try #require(Date.fromISODateString("2031-01-05"))
        try await repo.batchUpdateTodos(
            familyId: familyId,
            updates: [
                (
                    todoId: todos[1].id,
                    fields: [
                        "window_start": "2031-01-01",
                        "window_end": "2031-01-05",
                        "shift_intent": repo.encodeShiftIntent(.pinned(
                            windowStart: pinnedStart,
                            windowEnd: pinnedEnd,
                            precision: .period
                        ))
                    ]
                )
            ],
            actorMemberId: actorMemberId
        )

        let pinnedActivities = try await activities(familyId: familyId, action: .todoPinned)
        let pinnedActivity = try #require(pinnedActivities.first)
        let before = try #require(pinnedActivity["before_snapshot"] as? [[String: Any]])
        let after = try #require(pinnedActivity["after_snapshot"] as? [[String: Any]])
        assertTodoActivitySnapshotComplete(try #require(before.first))
        assertTodoActivitySnapshotComplete(try #require(after.first), actorMemberId: actorMemberId)
        #expect(before.first?["window_start"] as? String == todos[1].windowStart)
        #expect(after.first?["window_start"] as? String == "2031-01-01")
        #expect(after.first?["window_end"] as? String == "2031-01-05")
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

private extension TodoRepositoryIntegrationTests {
    @MainActor
    func activities(familyId: String, action: TodoActivityAction) async throws -> [[String: Any]] {
        let snapshot = try await UserRepository.firestoreDB
            .collection("family").document(familyId)
            .collection("activities")
            .getDocuments()
        return snapshot.documents
            .map { $0.data() }
            .filter { $0["action"] as? String == action.rawValue }
    }

    @MainActor
    func expectActivity(
        familyId: String,
        action: TodoActivityAction,
        beforeStatus: TodoStatus,
        afterStatus: TodoStatus,
        actorMemberId: String
    ) async throws {
        let matching = try await activities(familyId: familyId, action: action)
        let activity = try #require(matching.first)
        #expect(activity["created_by"] as? String == actorMemberId)
        let before = try #require(activity["before_snapshot"] as? [[String: Any]])
        let after = try #require(activity["after_snapshot"] as? [[String: Any]])
        #expect(before.count == 1)
        #expect(after.count == 1)
        assertTodoActivitySnapshotComplete(try #require(before.first))
        assertTodoActivitySnapshotComplete(try #require(after.first), actorMemberId: actorMemberId)
        #expect(before.first?["status"] as? String == beforeStatus.rawValue)
        #expect(after.first?["status"] as? String == afterStatus.rawValue)
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
