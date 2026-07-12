import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - FamilyDataStore Integration Tests (Firebase Emulator)

@Suite("FamilyDataStore Integration", .serialized, .tags(.integration))
struct FamilyDataStoreIntegrationTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    // MARK: - Helpers

    /// Seed an authenticated canonical family graph and return only the fixture and child ID.
    @MainActor
    private func seedFamilyWithChild() async throws -> (fixture: AuthenticatedFamilyFixture, memberId: String) {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-ds", includeChild: true)
        guard let memberId = fixture.childMemberIds.first else {
            throw FixtureError.missingChildMemberId
        }
        return (fixture, memberId)
    }

    /// Seed the current-schema guide projection atomically and verify its readback.
    @MainActor
    private func seedGuideGraph(
        fixture: AuthenticatedFamilyFixture,
        memberId: String,
        count: Int
    ) async throws {
        let db = UserRepository.firestoreDB
        let family = db.collection("family").document(fixture.familyId)
        let guideId = "ds-guide-canonical"
        let subscriptionId = "\(guideId)__\(memberId)"
        let anchorRef: [String: Any] = [
            "kind": AnchorKind.birthDate.rawValue,
            "owner_member_id": memberId
        ]
        let todoIds = (1...count).map { "\(subscriptionId)__item-\($0)" }
        let batch = db.batch()
        batch.setData([
            "guide_id": guideId,
            "guide_document_id": guideId,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId,
            "anchor_ref": anchorRef,
            "guide_version": 1,
            "subscribed_at": FieldValue.serverTimestamp(),
            "unsubscribed_at": NSNull(),
            "pending_upgrade_to": NSNull(),
            "approved_at": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ], forDocument: family.collection("guideSubscriptions").document(subscriptionId))
        for index in 1...count {
            batch.setData([
                "title": "DS Canonical Todo \(index)",
                "guide_id": guideId,
                "source_guide_id": guideId,
                "source_guide_item_id": "item-\(index)",
                "subscription_id": subscriptionId,
                "guide_version": 1,
                "subject_kind": SubjectKind.member.rawValue,
                "subject_member_id": memberId,
                "anchor_ref": anchorRef,
                "anchor_offset": NSNull(),
                "schedule_rule": ["calendar": "gregorian", "distance": ["day": index], "windowDuration": ["day": 7]],
                "shift_intent": ["kind": "none"],
                "sort_order": index,
                "window_start": "2099-0\(index)-01",
                "window_end": "2099-0\(index)-07",
                "precision": Precision.week.rawValue,
                "status": TodoStatus.pending.rawValue,
                "memo": NSNull(),
                "completed_at": NSNull(),
                "completed_by": NSNull(),
                "archived_at": NSNull(),
                "archived_by": NSNull(),
                "deleted_at": NSNull(),
                "pending_purge_at": NSNull(),
                "previous_status": NSNull(),
                "task_type": "pre_event_countdown",
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp(),
                "updated_by": fixture.parentMemberId
            ], forDocument: family.collection("todos").document(todoIds[index - 1]))
        }
        batch.setData([
            "action": TodoActivityAction.subscriptionSubscribed.rawValue,
            "created_by": fixture.parentMemberId,
            "target_todo_ids": todoIds,
            "before_snapshot": [],
            "after_snapshot": [],
            "previous_status": NSNull(),
            "created_at": FieldValue.serverTimestamp()
        ], forDocument: family.collection("activities").document("\(subscriptionId)__subscribed"))
        try await batch.commit()

        let subscription = try await family.collection("guideSubscriptions").document(subscriptionId).getDocument(source: .server)
        let todos = try await family.collection("todos").order(by: "sort_order").getDocuments(source: .server)
        let activity = try await family.collection("activities").document("\(subscriptionId)__subscribed").getDocument(source: .server)
        guard subscription.data()?["subject_member_id"] as? String == memberId,
              todos.documents.map(\.documentID) == todoIds,
              activity.data()?["created_by"] as? String == fixture.parentMemberId else {
            throw FixtureError.invalidGuideGraphReadback
        }
    }

    // MARK: - Computed Properties (recompute)

    @Test("recompute populates groupedTodos, completedCount, totalCount")
    @MainActor func recomputeFromTodos() async throws {
        let (fixture, memberId) = try await seedFamilyWithChild()
        defer { fixture.signOut() }
        try await seedGuideGraph(fixture: fixture, memberId: memberId, count: 3)
        let familyId = fixture.familyId;

        let todoRepo = TodoRepository()
        let todos = try await todoRepo.fetchTodos(familyId: familyId)
        #expect(todos.count == 3)

        // Create store and manually set todos (simulating what loadIfNeeded does)
        let store = FamilyDataStore()
        store.todos = todos

        #expect(store.totalCount == 3)
        #expect(store.completedCount == 0)
        #expect(store.deletedCount == 0)
        #expect(store.completionPercentage == 0)

        // Grouping: all should be categorized
        let allGrouped = store.groupedTodos.values.flatMap { $0 }
        #expect(allGrouped.count == 3)
    }

    @Test("recompute updates when todo status changes")
    @MainActor func recomputeAfterStatusChange() async throws {
        let (fixture, memberId) = try await seedFamilyWithChild()
        defer { fixture.signOut() }
        try await seedGuideGraph(fixture: fixture, memberId: memberId, count: 2)
        let familyId = fixture.familyId;

        let todoRepo = TodoRepository()
        var todos = try await todoRepo.fetchTodos(familyId: familyId)

        let store = FamilyDataStore()
        store.todos = todos

        #expect(store.totalCount == 2)
        #expect(store.completedCount == 0)

        // Mark one as done
        todos[0].status = .done
        store.todos = todos

        #expect(store.totalCount == 2)
        #expect(store.completedCount == 1)
        #expect(store.completionPercentage == 50)
        #expect(!store.groupedTodos.values.flatMap { $0 }.contains { $0.status == .done })

        // Archive one todo
        todos[1].status = .archived
        store.todos = todos

        #expect(store.totalCount == 1) // archived excluded from total
        #expect(store.completedCount == 1)
        #expect(store.deletedCount == 1)
        #expect(store.completionPercentage == 100)
    }

    @Test("completionRatio returns correct double value")
    @MainActor func completionRatio() async throws {
        let (fixture, memberId) = try await seedFamilyWithChild()
        defer { fixture.signOut() }
        try await seedGuideGraph(fixture: fixture, memberId: memberId, count: 4)
        let familyId = fixture.familyId;

        let todoRepo = TodoRepository()
        var todos = try await todoRepo.fetchTodos(familyId: familyId)

        let store = FamilyDataStore()

        // Empty state
        #expect(store.completionRatio == 0)

        // 1 of 4 done
        todos[0].status = .done
        store.todos = todos
        #expect(store.completionRatio == 0.25)
    }

    // MARK: - Member Helpers

    @Test("childMembers and parentMembers filter correctly")
    @MainActor func memberFiltering() async throws {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(id: "p1", name: "Mom", role: "parent", gender: "female", isBorn: true, birthDate: nil),
            FamilyMemberInfo(id: "p2", name: "Dad", role: "parent", gender: "male", isBorn: true, birthDate: nil),
            FamilyMemberInfo(id: "c1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: Date())
        ]

        #expect(store.childMembers.count == 1)
        #expect(store.childMembers.first?.name == "Yu")
        #expect(store.parentMembers.count == 2)
    }

    // MARK: - memberStats

    @Test("memberStats groups by member and counts correctly")
    @MainActor func memberStatsCalculation() async throws {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(id: "m1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: nil),
            FamilyMemberInfo(id: "m2", name: "Aki", role: "child", gender: "Girl", isBorn: true, birthDate: nil)
        ]
        store.todos = [
            makeTodo(id: "t1", memberId: "m1", status: .pending),
            makeTodo(id: "t2", memberId: "m1", status: .done),
            makeTodo(id: "t3", memberId: "m2", status: .pending),
            makeTodo(id: "t4", memberId: "m2", status: .done),
            makeTodo(id: "t5", memberId: "m2", status: .archived) // excluded from stats
        ]

        let stats = store.memberStats()
        #expect(stats.count == 2)

        let yuStat = stats.first { $0.name == "Yu" }
        #expect(yuStat?.completed == 1)
        #expect(yuStat?.total == 2)

        let akiStat = stats.first { $0.name == "Aki" }
        #expect(akiStat?.completed == 1)
        #expect(akiStat?.total == 2) // archived excluded
    }

    // MARK: - todosFor / rescheduleItems

    @Test("todosFor returns todos for specific category")
    @MainActor func todosForCategory() async throws {
        let store = FamilyDataStore()
        let today = Date().isoDateString
        store.todos = [
            makeTodo(id: "t1", windowStart: today, windowEnd: today, status: .pending),
            makeTodo(id: "t2", windowStart: "2099-01-01", windowEnd: "2099-01-07", status: .pending)
        ]

        let todayTodos = store.todosFor(.today)
        #expect(todayTodos.count == 1)
        #expect(todayTodos.first?.id == "t1")

        let futureTodos = store.todosFor(.future)
        #expect(futureTodos.count == 1)
    }

    @Test("rescheduleItems returns only pending overdue todos")
    @MainActor func rescheduleItemsFiltering() async throws {
        let store = FamilyDataStore()
        let yesterday = Calendar.current.date(byAdding: .day, value: -10, to: Date())!.isoDateString
        let pastEnd = Calendar.current.date(byAdding: .day, value: -5, to: Date())!.isoDateString
        store.todos = [
            makeTodo(id: "t1", windowStart: yesterday, windowEnd: pastEnd, status: .pending),
            makeTodo(id: "t2", windowStart: yesterday, windowEnd: pastEnd, status: .done)
        ]

        let items = store.rescheduleItems
        #expect(items.map(\.id) == ["t1"])
        #expect(items.allSatisfy { $0.status == .pending && $0.windowEnd < Date().isoDateString })
    }

    // MARK: - Test Helpers

    private func makeTodo(
        id: String,
        memberId: String = "m1",
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07",
        status: TodoStatus = .pending
    ) -> Todo {
        Todo(
            id: id,
            guideId: "g1",
            title: "Todo \(id)",
            subjectKindOverride: .member,
            subjectMemberIdOverride: memberId,
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: status == .done ? Date() : nil, taskType: nil, createdAt: nil
        )
    }
}

// MARK: - Skip helper

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
private enum FixtureError: Error {
    case missingChildMemberId
    case invalidGuideGraphReadback
}
