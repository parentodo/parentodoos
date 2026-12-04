import Foundation
import Testing
@testable import Parentodo

@Suite("Member revision kept for restore")
struct MemberRevisionTests {
    private func childDocument(revision: Int?) -> [String: Any] {
        var data: [String: Any] = ["name": "Yu", "role": "child", "gender": "Boy"]
        if let revision { data["revision"] = NSNumber(value: revision) }
        return data
    }

    private func child(revision: Int, archived: Bool) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: "child", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: nil,
            archivedAt: archived ? Date(timeIntervalSince1970: 1_800_000_000) : nil,
            archivedBy: archived ? "user-1" : nil,
            revision: revision
        )
    }

    @MainActor private func makeStore(
        _ todoRepo: MockTodoRepository,
        _ familyRepo: MockFamilyRepository,
        child: FamilyMemberInfo
    ) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: todoRepo, familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.currentUserId = "user-1"
        store.members = [child, makeMember(id: "parent-1", role: .parent, userId: "user-1")]
        return store
    }

    @Test("a fetched Member keeps the revision its document holds")
    @MainActor func fetchedMemberKeepsRevision() throws {
        let member = try #require(TodoRepository().decodeMember(id: "child", data: childDocument(revision: 3)))
        #expect(member.revision == 3)
    }

    @Test("a fetched Member with no revision field has revision 0")
    @MainActor func fetchedMemberWithoutRevision() throws {
        let member = try #require(TodoRepository().decodeMember(id: "child", data: childDocument(revision: nil)))
        #expect(member.revision == 0)
    }

    @Test("a restore of a fetched Member sends the revision its document holds")
    @MainActor func restoreSendsFetchedRevision() async throws {
        let familyRepo = MockFamilyRepository()
        let fetched = try #require(TodoRepository().decodeMember(id: "child", data: childDocument(revision: 3)))
        let store = makeStore(MockTodoRepository(), familyRepo, child: fetched)

        try await store.restoreMember(memberId: "child", restoreTodos: true)

        #expect(familyRepo.capturedExpectedMemberRevision == 3)
    }

    @Test("a second archive and restore sends the revision the server holds after the second archive")
    @MainActor func secondCycleSendsServerRevision() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 2, archived: false))

        todoRepo.stubbedMembers = [child(revision: 3, archived: true)]
        try await store.archiveMember(memberId: "child", by: "user-1")
        todoRepo.stubbedMembers = [child(revision: 4, archived: false)]
        try await store.restoreMember(memberId: "child", restoreTodos: true)
        #expect(familyRepo.capturedExpectedMemberRevision == 3, "the first restore names the first archive")

        todoRepo.stubbedMembers = [child(revision: 5, archived: true)]
        try await store.archiveMember(memberId: "child", by: "user-1")
        todoRepo.stubbedMembers = [child(revision: 6, archived: false)]
        try await store.restoreMember(memberId: "child", restoreTodos: true)
        #expect(familyRepo.capturedExpectedMemberRevision == 5, "the second restore names the second archive")
        #expect(store.members.first { $0.id == "child" }?.revision == 6)
    }

    @Test("a restore the server replays while the Member is archived again leaves the Member archived")
    @MainActor func replayedRestoreKeepsServerArchive() async throws {
        let todoRepo = MockTodoRepository()
        let store = makeStore(todoRepo, MockFamilyRepository(), child: child(revision: 3, archived: true))
        todoRepo.stubbedMembers = [child(revision: 5, archived: true)]

        try await store.restoreMember(memberId: "child", restoreTodos: true)

        let kept = try #require(store.members.first { $0.id == "child" })
        #expect(kept.isArchived, "the app shows what the server holds, not the replayed restore")
        #expect(kept.revision == 5)
    }
}
