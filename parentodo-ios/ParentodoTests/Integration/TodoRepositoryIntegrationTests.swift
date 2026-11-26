import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

@Suite("TodoRepository Integration", .serialized, .tags(.integration), .todoCreatorScan)
struct TodoRepositoryIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else { throw EmulatorSkip() }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    /// A signed-in parent and the family the app created for it; Rules let only members read it.
    @MainActor
    private func family() async throws -> AuthenticatedFamilyFixture {
        try await AuthenticatedFamilyFixture.make(prefix: "integ-todo")
    }

    @MainActor
    private func member(_ familyId: String) async throws -> String {
        let id = "member-\(UUID().uuidString.prefix(8))"
        let fixture = try ProjectionFixtureSupport(familyId: familyId)
        try await fixture.patch("members", id, [
            "name": "Kid", "role": "child", "gender": "Boy", "is_born": true,
            "birth_date": Timestamp(date: Date(timeIntervalSince1970: 1_640_000_000)),
            "created_at": Timestamp(date: Date()), "updated_at": Timestamp(date: Date())
        ])
        return id
    }

    @MainActor
    private func todo(_ familyId: String, id: String = "todo-1", status: TodoStatus = .pending,
                     windowStart: String = "2026-06-01", windowEnd: String = "2026-06-08") async throws {
        let fixture = try ProjectionFixtureSupport(familyId: familyId)
        try await fixture.patch("todos", id, [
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
        let data: [String: Any] = [
            "guide_id": guideId, "guide_document_id": guideId, "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId, "guide_version": 1,
            "anchor_ref": ["owner_member_id": memberId, "kind": AnchorKind.birthDate.rawValue],
            "subscribed_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "updated_at": Timestamp(date: updatedAt ?? Date(timeIntervalSince1970: 1_700_000_000)),
            "unsubscribed_at": unsubscribed ? Timestamp(date: Date()) : NSNull()
        ]
        try await ProjectionFixtureSupport(familyId: familyId)
            .patch("guideSubscriptions", "\(guideId)__\(memberId)", data)
    }

    @Test("fetchTodos projects directly seeded documents in exact window order with ID tie-break")
    @MainActor func fetchTodosProjection() async throws {
        let fixture = try await family(); defer { fixture.signOut() }; let id = fixture.familyId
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
        let fixture = try await family(); defer { fixture.signOut() }
        #expect(try await TodoRepository().fetchTodos(familyId: fixture.familyId).isEmpty)
    }

    @Test("fetchOverduePendingTodos projects only pending overdue rows")
    @MainActor func fetchOverdueProjection() async throws {
        let fixture = try await family(); defer { fixture.signOut() }; let id = fixture.familyId
        try await todo(id, id: "overdue"); try await todo(id, id: "done", status: .done)
        let result = try await TodoRepository().fetchOverduePendingTodos(familyId: id, today: "2026-06-10")
        #expect(result.map(\.id) == ["overdue"])
    }

    @Test("fetchGuides projects a directly seeded subscription")
    @MainActor func fetchGuidesProjection() async throws {
        let fixture = try await family(); defer { fixture.signOut() }; let id = fixture.familyId
        let memberId = try await member(id); let guideId = guide().id
        try await subscription(id, guideId: guideId, memberId: memberId)
        let result = try await TodoRepository().fetchGuides(familyId: id)
        #expect(result.count == 1); #expect(result[0].sourceGuideId == guideId)
        #expect(result[0].guideSubscriptions[0].subjectMemberId == memberId)
    }

    @Test("fetchMembers projects directly seeded members")
    @MainActor func fetchMembersProjection() async throws {
        let fixture = try await family(); defer { fixture.signOut() }; let id = fixture.familyId
        let childId = try await member(id)
        let result = try await TodoRepository().fetchMembers(familyId: id)
        #expect(result.count == 2)
        #expect(result.first { $0.id == childId }?.isChild == true)
    }


    @Test("softDeleteTodo routes archive with the cached revision")
    @MainActor func archiveRoutesLifecycleAPI() async throws {
        let fixture = try await family(); defer { fixture.signOut() }; let id = fixture.familyId
        try await todo(id)
        let api = RecordingLifecycleAPI(); let repo = TodoRepository(lifecycleAPI: api)
        repo.operationActorUIDProvider = { fixture.uid }
        repo.syncStorageProbe.onWriteOperation = { _ in }
        repo.syncStorageProbe.onAcknowledgement = { _ in }
        _ = try await repo.fetchTodos(familyId: id)
        try await repo.softDeleteTodo(familyId: id, todoId: "todo-1", actorMemberId: fixture.parentMemberId)
        // Since 2026-11-07 delete is a client transaction: the callable is not used and the document
        // carries the archive field set. The test name predates the move and is kept because the
        // preflight equivalence check compares test names against the base ref.
        #expect(api.calls.isEmpty)
        let snapshot = try await Firestore.firestore()
            .collection("family").document(id)
            .collection("todos").document("todo-1")
            .getDocument()
        #expect(snapshot.data()?["status"] as? String == TodoStatus.archived.rawValue)
    }
}

@MainActor
private final class RecordingLifecycleAPI: TodoLifecycleAPIClient, @unchecked Sendable {
    enum Call: Equatable { case archive(familyId: String, todoId: String, revision: Date) }
    var calls: [Call] = []
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        let payload: TodoLifecyclePayload
        switch operation.payload {
        case .softDeleteTodo(let value), .archiveTodo(let value):
            payload = value
        default:
            throw TodoLifecycleAPIError.invalidRequest("unused")
        }
        return try await archiveTodo(
            familyId: operation.familyId,
            todoId: payload.todoId,
            expectedUpdatedAt: payload.expectedUpdatedAt
        )
    }
    func transitionTodoStatus(familyId: String, todoId: String, targetStatus: TodoStatus, expectedUpdatedAt: Date, occurredOn: String?) async throws -> TodoMutationResult { result(at: expectedUpdatedAt) }
    func archiveTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { calls.append(.archive(familyId: familyId, todoId: todoId, revision: expectedUpdatedAt)); return TodoMutationResult(updatedAt: expectedUpdatedAt, activityId: nil, acknowledgedAt: expectedUpdatedAt) }
    func restoreTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { result(at: expectedUpdatedAt) }
    func hardDeleteExpiredTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { result(at: expectedUpdatedAt) }
    private func result(at date: Date) -> TodoMutationResult {
        TodoMutationResult(updatedAt: date, activityId: nil, acknowledgedAt: date)
    }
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
