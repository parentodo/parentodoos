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
    private func seedFullFamily() async throws -> (familyId: String, memberId: String, uid: String) {
        let uid = "integ-load-\(UUID().uuidString.prefix(8))"
        let db = UserRepository.firestoreDB

        try await db.collection("users").document(uid).setData([
            "uid": uid,
            "email": "\(uid)@test.com",
            "onboarded": true,
            "family_id": NSNull(),
            "member_id": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])

        let repo = FamilyRepository()
        let result = try await repo.createFamily(
            userId: uid,
            memberName: "Mom",
            gender: "female",
            birthDate: nil,
            children: [
                ChildInput(name: "Yu", gender: "Boy",
                           birthDate: Date(timeIntervalSince1970: 1_700_000_000), isBorn: true)
            ]
        )
        guard let memberId = result.childMemberIds.first, !memberId.isEmpty else {
            throw FixtureError.missingChildMemberId
        }
        return (result.familyId, memberId, uid)
    }

    @MainActor
    private func seedTodos(familyId: String, memberId: String) async throws {
        let db = UserRepository.firestoreDB
        let guideId = "load-guide-\(UUID().uuidString.prefix(6))"
        let subscriptionId = "\(guideId)__\(memberId)"
        let anchorRef: [String: Any] = [
            "kind": AnchorKind.birthDate.rawValue,
            "owner_member_id": memberId
        ]

        try await db.collection("family").document(familyId)
            .collection("guideSubscriptions").document(subscriptionId).setData([
                "guide_id": guideId,
                "guide_document_id": guideId,
                "subject_kind": "member",
                "subject_member_id": memberId,
                "anchor_ref": anchorRef,
                "guide_version": 1,
                "active": true,
                "active_generation": "generation-1",
                "created_at": FieldValue.serverTimestamp(),
                "subscribed_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ])

        let todos = db.collection("family").document(familyId).collection("todos")
        for (id, title, month) in [("li-1", "Load Todo 1", 1), ("li-2", "Load Todo 2", 2)] {
            try await todos.document(id).setData([
                "guide_id": guideId,
                "source_guide_item_id": id,
                "subscription_id": subscriptionId,
                "title": title,
                "subject_kind": "member",
                "subject_member_id": memberId,
                "anchor_ref": anchorRef,
                "guide_version": 1,
                "sort_order": month,
                "window_start": "2099-0\(month)-01",
                "window_end": "2099-0\(month)-07",
                "precision": "week",
                "status": "pending",
                "task_type": "pre_event_countdown",
                "created_at": FieldValue.serverTimestamp(),
                "updated_at": FieldValue.serverTimestamp()
            ])
        }
    }

    // MARK: - loadIfNeeded

    @Test("loadIfNeeded populates members and guides")
    @MainActor func loadIfNeededBasic() async throws {
        let (familyId, memberId, uid) = try await seedFullFamily()
        try await seedTodos(familyId: familyId, memberId: memberId)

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
        let (familyId, _, uid) = try await seedFullFamily()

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
        let (familyId, memberId, uid) = try await seedFullFamily()
        try await seedTodos(familyId: familyId, memberId: memberId)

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
        let (familyId, memberId, uid) = try await seedFullFamily()
        try await seedTodos(familyId: familyId, memberId: memberId)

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
        let (familyId, memberId, uid) = try await seedFullFamily()
        try await seedTodos(familyId: familyId, memberId: memberId)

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
}
