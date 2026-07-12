import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - FamilyDataStore Load Integration Tests

@Suite("FamilyDataStore Load Integration", .serialized, .tags(.integration))
struct FamilyDataStoreLoadTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    // MARK: - Helpers

    @MainActor
    private func seedFullFamily() async throws -> (fixture: AuthenticatedFamilyFixture, memberId: String) {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-load", includeChild: true)
        guard let memberId = fixture.childMemberIds.first else {
            throw FixtureError.missingChildMemberId
        }
        return (fixture, memberId)
    }

    @MainActor
    private func seedGuideGraph(
        fixture: AuthenticatedFamilyFixture,
        memberId: String
    ) async throws {
        let db = UserRepository.firestoreDB
        let family = db.collection("family").document(fixture.familyId)
        let guideId = "load-guide-canonical"
        let subscriptionId = "\(guideId)__\(memberId)"
        let anchorRef: [String: Any] = [
            "kind": AnchorKind.birthDate.rawValue,
            "owner_member_id": memberId
        ]
        let todoIds = (1...2).map { "\(subscriptionId)__item-\($0)" }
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
        for index in 1...2 {
            batch.setData([
                "title": "Load Canonical Todo \(index)",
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

    // MARK: - loadIfNeeded

    @Test("loadIfNeeded populates members and guides")
    @MainActor func loadIfNeededBasic() async throws {
        let (fixture, memberId) = try await seedFullFamily()
        defer { fixture.signOut() }
        try await seedGuideGraph(fixture: fixture, memberId: memberId)
        let familyId = fixture.familyId
        let uid = fixture.uid

        let store = FamilyDataStore()
        store.familyId = familyId
        #expect(store.isLoaded == false)
        #expect(store.members.isEmpty)

        await store.loadIfNeeded(uid: uid)

        #expect(store.isLoaded == true)
        #expect(!store.members.isEmpty)
        #expect(!store.activeGuides.isEmpty)
    }

    @Test("loadIfNeeded is idempotent")
    @MainActor func loadIfNeededIdempotent() async throws {
        let (fixture, memberId) = try await seedFullFamily()
        defer { fixture.signOut() }
        try await seedGuideGraph(fixture: fixture, memberId: memberId)
        let familyId = fixture.familyId
        let uid = fixture.uid

        let store = FamilyDataStore()
        store.familyId = familyId

        await store.loadIfNeeded(uid: uid)
        let memberCount = store.members.count

        // Second call should not reload
        await store.loadIfNeeded(uid: uid)
        #expect(store.members.count == memberCount)
    }

    // MARK: - toggleTodo repository routing

    @Test("toggleTodo routes through the repository and updates optimistically")
    @MainActor func toggleTodoRoutesMutation() async throws {
        let (fixture, memberId) = try await seedFullFamily()
        defer { fixture.signOut() }
        try await seedGuideGraph(fixture: fixture, memberId: memberId)
        let familyId = fixture.familyId
        let uid = fixture.uid

        let readRepo = TodoRepository()
        let todos = try await readRepo.fetchTodos(familyId: familyId)
        let todoId = todos.first!.id
        let recordingRepo = MockTodoRepository()
        recordingRepo.stubbedTodos = todos

        let store = FamilyDataStore(todoRepo: recordingRepo)
        store.familyId = familyId
        store.todos = todos
        store.currentUserId = uid
        store.members = [FamilyMemberInfo(id: "parent", name: "Mom", role: "parent",
                                          gender: "female", isBorn: true, birthDate: nil,
                                          userId: uid)]

        store.toggleTodo(todoId)

        #expect(store.todos.first { $0.id == todoId }?.status == .done)
        await waitUntil { recordingRepo.toggleCalled }
        #expect(recordingRepo.toggleCalled)
        #expect(recordingRepo.capturedToggleTodoId == todoId)
    }

    // MARK: - softDeleteTodo repository routing

    @Test("softDeleteTodo routes through the repository and updates optimistically")
    @MainActor func softDeleteRoutesMutation() async throws {
        let (fixture, memberId) = try await seedFullFamily()
        defer { fixture.signOut() }
        try await seedGuideGraph(fixture: fixture, memberId: memberId)
        let familyId = fixture.familyId
        let uid = fixture.uid

        let readRepo = TodoRepository()
        let todos = try await readRepo.fetchTodos(familyId: familyId)
        let todoId = todos.first!.id
        let recordingRepo = MockTodoRepository()
        recordingRepo.stubbedTodos = todos

        let store = FamilyDataStore(todoRepo: recordingRepo)
        store.familyId = familyId
        store.todos = todos
        store.currentUserId = uid
        store.members = [FamilyMemberInfo(id: "parent", name: "Mom", role: "parent",
                                          gender: "female", isBorn: true, birthDate: nil,
                                          userId: uid)]

        store.softDeleteTodo(todoId)

        #expect(store.todos.first { $0.id == todoId }?.status == .archived)
        await waitUntil { recordingRepo.softDeleteCalled }
        #expect(recordingRepo.softDeleteCalled)
        #expect(recordingRepo.capturedLifecycleTodoId == todoId)
    }

    @Test("applyShiftWithChain routes through the repository and updates optimistically")
    @MainActor func shiftWithChainRoutesMutation() async throws {
        let (fixture, memberId) = try await seedFullFamily()
        defer { fixture.signOut() }
        try await seedGuideGraph(fixture: fixture, memberId: memberId)
        let familyId = fixture.familyId
        let uid = fixture.uid

        let readRepo = TodoRepository()
        let todos = try await readRepo.fetchTodos(familyId: familyId)
        let targetId = todos.first!.id
        let committed = try ScheduleShiftService.shiftWithChain(
            target: todos.first!,
            allTodos: todos,
            offset: DateComponents(day: 7),
            today: Date().isoDateString
        )
        let recordingRepo = MockTodoRepository()
        recordingRepo.stubbedTodos = todos
        recordingRepo.chainShiftTransactionResult = committed

        let store = FamilyDataStore(todoRepo: recordingRepo)
        store.familyId = familyId
        store.todos = todos
        store.currentUserId = uid
        store.members = [FamilyMemberInfo(id: "parent", name: "Mom", role: "parent",
                                          gender: "female", isBorn: true, birthDate: nil,
                                          userId: uid)]

        let originalStart = todos.first!.windowStart
        await store.applyShiftWithChain(todoId: targetId, deltaDays: 7)

        #expect(store.todos.first { $0.id == targetId }?.windowStart != originalStart)
        await waitUntil { recordingRepo.chainShiftTransactionCalled }
        #expect(recordingRepo.chainShiftTransactionCalled)
        #expect(recordingRepo.capturedChainShiftTargetTodoId == targetId)
    }
}
@MainActor
private func waitUntil(
    timeout: Int = 100,
    _ predicate: () -> Bool
) async {
    for _ in 0..<timeout {
        if predicate() {
            return
        }
        await Task.yield()
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
private enum FixtureError: Error {
    case missingChildMemberId
    case invalidGuideGraphReadback
}
