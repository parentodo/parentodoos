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
        return (result.familyId, result.childMemberIds.first ?? "", uid)
    }

    @MainActor
    private func seedTodos(familyId: String, memberId: String) async throws {
        let repo = TodoRepository()
        let guide = Guide(
            id: "load-guide-\(UUID().uuidString.prefix(6))",
            anchorType: .birthDate, schoolSystem: nil,
            title: "Load Test Guide", subtitle: "Test", icon: "star",
            items: [
                GuideItem(id: "li-1", title: "Load Todo 1",
                          scheduleRule: ScheduleRule(distance: DateComponents(month: 1),
                                                    windowDuration: .components(DateComponents(day: 7))),
                          sortOrder: 1, taskType: .preEventCountdown),
                GuideItem(id: "li-2", title: "Load Todo 2",
                          scheduleRule: ScheduleRule(distance: DateComponents(month: 2),
                                                    windowDuration: .components(DateComponents(day: 7))),
                          sortOrder: 2, taskType: .preEventCountdown)
            ]
        )
        try await repo.createFromGuide(familyId: familyId, guide: guide,
                                        memberId: memberId, anchorDate: Date())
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

    // MARK: - toggleTodo via emulator

    @Test("toggleTodo persists to Firestore")
    @MainActor func toggleTodoPersists() async throws {
        let (familyId, memberId, uid) = try await seedFullFamily()
        try await seedTodos(familyId: familyId, memberId: memberId)

        let todoRepo = TodoRepository()
        let todos = try await todoRepo.fetchTodos(familyId: familyId)
        let todoId = todos.first!.id

        let store = FamilyDataStore()
        store.familyId = familyId
        store.todos = todos
        store.currentUserId = uid
        store.members = try await todoRepo.fetchMembers(familyId: familyId)

        // Toggle open → done (optimistic)
        store.toggleTodo(todoId)
        #expect(store.todos.first { $0.id == todoId }?.status == .done)

        // Wait for Firestore write
        try await Task.sleep(for: .milliseconds(500))

        // Verify persisted
        let refreshed = try await todoRepo.fetchTodos(familyId: familyId)
        #expect(refreshed.first { $0.id == todoId }?.status == .done)
    }

    // MARK: - softDeleteTodo via emulator

    @Test("softDeleteTodo persists to Firestore")
    @MainActor func softDeletePersists() async throws {
        let (familyId, memberId, uid) = try await seedFullFamily()
        try await seedTodos(familyId: familyId, memberId: memberId)

        let todoRepo = TodoRepository()
        let todos = try await todoRepo.fetchTodos(familyId: familyId)
        let todoId = todos.first!.id

        let store = FamilyDataStore()
        store.familyId = familyId
        store.todos = todos
        store.currentUserId = uid
        store.members = try await todoRepo.fetchMembers(familyId: familyId)

        store.softDeleteTodo(todoId)
        #expect(store.todos.first { $0.id == todoId }?.status == .archived)

        try await Task.sleep(for: .milliseconds(500))

        let refreshed = try await todoRepo.fetchTodos(familyId: familyId)
        #expect(refreshed.first { $0.id == todoId }?.status == .archived)
    }

    // MARK: - applyShiftWithChain via emulator

    @Test("applyShiftWithChain persists window changes")
    @MainActor func shiftWithChainPersists() async throws {
        let (familyId, memberId, uid) = try await seedFullFamily()
        try await seedTodos(familyId: familyId, memberId: memberId)

        let todoRepo = TodoRepository()
        let todos = try await todoRepo.fetchTodos(familyId: familyId)

        let store = FamilyDataStore()
        store.familyId = familyId
        store.todos = todos
        store.currentUserId = uid
        store.members = try await todoRepo.fetchMembers(familyId: familyId)

        let targetId = todos.first!.id
        let originalStart = todos.first!.windowStart

        await store.applyShiftWithChain(todoId: targetId, deltaDays: 7)

        // Verify optimistic update
        let shifted = store.todos.first { $0.id == targetId }
        #expect(shifted?.windowStart != originalStart)

        try await Task.sleep(for: .milliseconds(500))

        // Verify persisted
        let refreshed = try await todoRepo.fetchTodos(familyId: familyId)
        let persisted = refreshed.first { $0.id == targetId }
        #expect(persisted?.windowStart != originalStart)
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
