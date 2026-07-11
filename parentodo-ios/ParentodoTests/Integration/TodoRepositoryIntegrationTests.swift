import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

@Suite("TodoRepository Integration", .serialized, .tags(.integration))
struct TodoRepositoryIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else { throw EmulatorSkip() }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @MainActor
    private func family() async throws -> String {
        let id = "integ-todo-\(UUID().uuidString.prefix(8))"
        try await UserRepository.firestoreDB.collection("family").document(id).setData([
            "created_by": "test-user", "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"], "archived_parent_user_ids": [],
            "created_at": Timestamp(date: Date()), "updated_at": Timestamp(date: Date())
        ])
        return id
    }

    @MainActor
    private func member(_ familyId: String) async throws -> String {
        let ref = UserRepository.firestoreDB.collection("family").document(familyId)
            .collection("members").document()
        try await ref.setData([
            "name": "Kid", "role": "child", "gender": "Boy", "is_born": true,
            "birth_date": Timestamp(date: Date(timeIntervalSince1970: 1_640_000_000)),
            "created_at": Timestamp(date: Date()), "updated_at": Timestamp(date: Date())
        ])
        return ref.documentID
    }

    @MainActor
    private func todo(_ familyId: String, id: String = "todo-1", status: TodoStatus = .pending,
                     windowStart: String = "2026-06-01", windowEnd: String = "2026-06-08") async throws {
        try await UserRepository.firestoreDB.collection("family").document(familyId).collection("todos")
            .document(id).setData([
                "title": id, "subject_kind": SubjectKind.family.rawValue,
                "subject_member_id": NSNull(), "guide_id": NSNull(), "source_guide_id": NSNull(),
                "source_guide_item_id": NSNull(), "subscription_id": NSNull(), "guide_version": NSNull(),
                "anchor_ref": NSNull(), "anchor_offset": NSNull(), "schedule_rule": NSNull(),
                "shift_intent": ["kind": "none"], "sort_order": 1,
                "window_start": windowStart, "window_end": windowEnd,
                "precision": Precision.day.rawValue, "status": status.rawValue,
                "memo": NSNull(), "completed_at": NSNull(), "completed_by": NSNull(),
                "archived_at": NSNull(), "archived_by": NSNull(), "deleted_at": NSNull(),
                "pending_purge_at": NSNull(), "previous_status": NSNull(), "task_type": NSNull(),
                "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_699_999_000)),
                "updated_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
                "updated_by": "fixture"
            ])
    }

    private func guide() -> Guide {
        Guide(id: "guide-\(UUID().uuidString.prefix(6))", anchorType: .birthDate,
              schoolSystem: nil, title: "Fixture guide", subtitle: "Fixture", icon: "checkmark",
              items: [GuideItem(id: "item-1", title: "Todo", scheduleRule: ScheduleRule(
                  distance: DateComponents(month: 1),
                  windowDuration: .components(DateComponents(day: 7))
              ), sortOrder: 1, taskType: nil)])
    }

    @MainActor
    private func subscription(_ familyId: String, guideId: String, memberId: String,
                              updatedAt: Date? = nil, unsubscribed: Bool = false) async throws {
        var data: [String: Any] = [
            "guide_id": guideId, "guide_document_id": guideId, "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId, "guide_version": 1,
            "anchor_ref": ["owner_member_id": memberId, "kind": AnchorKind.birthDate.rawValue],
            "started_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "updated_at": Timestamp(date: updatedAt ?? Date(timeIntervalSince1970: 1_700_000_000)),
            "unsubscribed_at": unsubscribed ? Timestamp(date: Date()) : NSNull()
        ]
        try await UserRepository.firestoreDB.collection("family").document(familyId)
            .collection("guideSubscriptions").document("\(guideId)__\(memberId)").setData(data)
    }

    @Test("fetchTodos projects directly seeded documents in exact window order with ID tie-break")
    @MainActor func fetchTodosProjection() async throws {
        let id = try await family()
        try await todo(id, id: "z-tie", windowStart: "2026-06-02", windowEnd: "2026-06-09")
        try await todo(id, id: "late", windowStart: "2026-06-03", windowEnd: "2026-06-10")
        try await todo(id, id: "a-tie", windowStart: "2026-06-02", windowEnd: "2026-06-09")
        let repo = TodoRepository()
        let result = try await repo.fetchTodos(familyId: id)
        #expect(result.map(\.id) == ["a-tie", "z-tie", "late"])
        #expect(result.map(\.windowStart) == ["2026-06-02", "2026-06-02", "2026-06-03"])
        #expect(result.allSatisfy { $0.windowStart <= $0.windowEnd })
        #expect(result.allSatisfy { $0.status == .pending })
    }

    @Test("fetchTodos returns empty for a family without todos")
    @MainActor func fetchTodosEmpty() async throws {
        let id = try await family(); #expect(try await TodoRepository().fetchTodos(familyId: id).isEmpty)
    }

    @Test("fetchOverduePendingTodos projects only pending overdue rows")
    @MainActor func fetchOverdueProjection() async throws {
        let id = try await family(); try await todo(id, id: "overdue"); try await todo(id, id: "done", status: .done)
        let result = try await TodoRepository().fetchOverduePendingTodos(familyId: id, today: "2026-06-10")
        #expect(result.map(\.id) == ["overdue"])
    }

    @Test("fetchGuides projects a directly seeded subscription")
    @MainActor func fetchGuidesProjection() async throws {
        let id = try await family(); let memberId = try await member(id); let guideId = guide().id
        try await subscription(id, guideId: guideId, memberId: memberId)
        let result = try await TodoRepository().fetchGuides(familyId: id)
        #expect(result.count == 1); #expect(result[0].sourceGuideId == guideId)
        #expect(result[0].guideSubscriptions[0].subjectMemberId == memberId)
    }

    @Test("fetchMembers projects directly seeded members")
    @MainActor func fetchMembersProjection() async throws {
        let id = try await family(); _ = try await member(id)
        let result = try await TodoRepository().fetchMembers(familyId: id)
        #expect(result.count == 1); #expect(result[0].isChild)
    }

    @Test("createFromGuide routes a new subscription to subscribe")
    @MainActor func createRoutesSubscribe() async throws {
        let id = try await family(); let memberId = try await member(id); let g = guide()
        let api = RecordingLifecycleAPI(); let repo = TodoRepository(lifecycleAPI: api)
        try await repo.createFromGuide(familyId: id, guide: g, memberId: memberId)
        #expect(api.calls == [.subscribe(guideId: g.id, memberId: memberId, revision: nil)])
    }

    @Test("createFromGuide routes an existing subscription to resubscribe with its revision")
    @MainActor func createRoutesResubscribe() async throws {
        let id = try await family(); let memberId = try await member(id); let g = guide()
        let revision = Date(timeIntervalSince1970: 1_700_000_123)
        try await subscription(id, guideId: g.id, memberId: memberId, updatedAt: revision, unsubscribed: true)
        let api = RecordingLifecycleAPI(); let repo = TodoRepository(lifecycleAPI: api)
        try await repo.createFromGuide(familyId: id, guide: g, memberId: memberId)
        #expect(api.calls == [.resubscribe(guideId: g.id, memberId: memberId, revision: revision)])
    }

    @Test("softDeleteTodo routes archive with the cached revision")
    @MainActor func archiveRoutesLifecycleAPI() async throws {
        let id = try await family(); try await todo(id)
        let api = RecordingLifecycleAPI(); let repo = TodoRepository(lifecycleAPI: api)
        _ = try await repo.fetchTodos(familyId: id)
        try await repo.softDeleteTodo(familyId: id, todoId: "todo-1", actorMemberId: "parent-actor")
        #expect(api.calls == [.archive(familyId: id, todoId: "todo-1", revision: Date(timeIntervalSince1970: 1_700_000_000))])
    }
}

@MainActor
private final class RecordingLifecycleAPI: TodoLifecycleAPIClient, @unchecked Sendable {
    enum Call: Equatable { case subscribe(guideId: String, memberId: String, revision: Date?), resubscribe(guideId: String, memberId: String, revision: Date?), archive(familyId: String, todoId: String, revision: Date) }
    var calls: [Call] = []
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult { TodoMutationResult(updatedAt: Date(), activityId: nil, acknowledgedAt: Date()) }
    func transitionTodoStatus(familyId: String, todoId: String, targetStatus: TodoStatus, expectedUpdatedAt: Date) async throws -> TodoMutationResult { result(at: expectedUpdatedAt) }
    func archiveTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { calls.append(.archive(familyId: familyId, todoId: todoId, revision: expectedUpdatedAt)); return TodoMutationResult(updatedAt: expectedUpdatedAt, activityId: nil, acknowledgedAt: expectedUpdatedAt) }
    func restoreTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { result(at: expectedUpdatedAt) }
    func hardDeleteExpiredTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { result(at: expectedUpdatedAt) }
    func subscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws { calls.append(.subscribe(guideId: guideId, memberId: subjectMemberId, revision: expectedSubscriptionUpdatedAt)) }
    private func result(at date: Date) -> TodoMutationResult {
        TodoMutationResult(updatedAt: date, activityId: nil, acknowledgedAt: date)
    }
    func resubscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws { calls.append(.resubscribe(guideId: guideId, memberId: subjectMemberId, revision: expectedSubscriptionUpdatedAt)) }
    func upgradeGuide(guideId: String, subjectMemberId: String, toVersion: Int, expectedSubscriptionUpdatedAt: Date?) async throws {}
    func unsubscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws {}
    func shiftChain(familyId: String, targetTodoId: String, affectedTodoIds: [String], offset: DateComponents, expectedUpdatedAtByTodoId: [String: Date]) async throws {}
    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt] {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }
    func createCustomTodos(familyId: String, request: TodoCustomTodoRequest) async throws -> [Todo] {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible { let description = "Firebase emulator not reachable — skipping integration tests" }
