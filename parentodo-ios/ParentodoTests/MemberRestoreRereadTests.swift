import Foundation
import Testing
@testable import Parentodo

private struct RereadError: Error {}

@Suite("Member restore re-reads the server")
struct MemberRestoreRereadTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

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
        store.clock = { now }
        store.calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
            return calendar
        }
        store.members = [child, makeMember(id: "parent-1", role: .parent, userId: "user-1")]
        return store
    }

    @MainActor private func kept(_ store: FamilyDataStore) -> FamilyMemberInfo? {
        store.members.first { $0.id == "child" }
    }

    private func pendingTodo(_ id: String) -> Todo {
        let today = "2027-01-15"
        return Todo(
            id: id, guideId: nil, title: "Child Todo", subjectKindOverride: .member, subjectMemberIdOverride: "child",
            scheduleRule: nil, sortOrder: 1, windowStart: today, windowEnd: today, precision: .day, dueAt: nil,
            memo: nil, status: .pending, completedAt: nil, taskType: nil, createdAt: now, archivedAt: nil,
            archivedBy: nil, deletedAt: nil, pendingPurgeAt: nil, previousStatus: nil
        )
    }

    @Test("a restore the server replays while the Member is archived keeps its Todos archived and not completable")
    @MainActor func replayKeepsTodosArchived() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 2, archived: false))
        store.todos = [pendingTodo("t1")]
        todoRepo.stubbedMembers = [child(revision: 3, archived: true)]
        try await store.archiveMember(memberId: "child", by: "user-1")
        #expect(store.todos.first?.status == .archived, "precondition: archive mirrors the Todo archived")

        try await store.restoreMember(memberId: "child", restoreTodos: true)

        #expect(kept(store)?.isArchived == true, "precondition: Member shown archived")
        #expect(store.todos.first?.status == .archived, "a Todo the server holds archived is shown restored")
        #expect(!store.todosFor(.today).contains { $0.id == "t1" }, "Home lists the Todo of an archived Member")
        await store.toggleTodo("t1")?.value
        #expect(!todoRepo.toggleCalled, "the user can complete a Todo of an archived Member")
    }

    @Test("after a failed re-read a restore reads the server's revision first and sends no stale one")
    @MainActor func failedRereadIsNotTrusted() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 2, archived: false))
        todoRepo.fetchMembersError = RereadError()
        try await store.archiveMember(memberId: "child", by: "user-1")

        await #expect(throws: RereadError.self, "a restore went ahead on a revision no read confirmed") {
            try await store.restoreMember(memberId: "child", restoreTodos: true)
        }
        #expect(!familyRepo.restoreMemberCalled, "a restore sent the revision a failed re-read left behind")

        todoRepo.fetchMembersError = nil
        todoRepo.stubbedMembers = [child(revision: 3, archived: true)]
        try await store.restoreMember(memberId: "child", restoreTodos: true)
        #expect(familyRepo.capturedExpectedMemberRevision == 3, "the restore names the revision the server holds")
    }

    @Test("the re-read after a restore ignores the cached copy from before the call")
    @MainActor func rereadIgnoresCachedCopy() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 3, archived: true))
        todoRepo.cachedMembers = [child(revision: 3, archived: true)]
        todoRepo.stubbedMembers = [child(revision: 3, archived: true)]
        familyRepo.onRestoreMember = { todoRepo.stubbedMembers = [child(revision: 4, archived: false)] }

        try await store.restoreMember(memberId: "child", restoreTodos: true)

        #expect(familyRepo.capturedExpectedMemberRevision == 3)
        #expect(kept(store)?.isArchived == false, "a restored Member is shown archived from the cache")
        #expect(kept(store)?.revision == 4, "the next request would name the cached revision")
    }

    @Test("a refused restore re-reads the Member so the next try can succeed")
    @MainActor func refusedRestoreRereads() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 2, archived: true))
        familyRepo.restoreMemberError = RereadError()
        todoRepo.stubbedMembers = [child(revision: 5, archived: true)]

        await #expect(throws: RereadError.self) {
            try await store.restoreMember(memberId: "child", restoreTodos: true)
        }

        #expect(todoRepo.fetchMembersCallCount > 0, "a refused restore never re-reads")
        #expect(kept(store)?.revision == 5, "the retry sends the same stale revision")
    }

    @Test("a restore whose reply is lost shows the Member the server restored")
    @MainActor func lostReplyShowsServerRestore() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 3, archived: true))
        familyRepo.restoreMemberError = RereadError()
        todoRepo.stubbedMembers = [child(revision: 3, archived: true)]
        familyRepo.onRestoreMember = { todoRepo.stubbedMembers = [child(revision: 4, archived: false)] }

        await #expect(throws: RereadError.self) {
            try await store.restoreMember(memberId: "child", restoreTodos: false)
        }

        #expect(kept(store)?.isArchived == false, "the app shows archived a Member the server restored")
        #expect(kept(store)?.revision == 4)
    }

    @Test("a new session does not carry a failed re-read over to its first restore")
    @MainActor func resetSessionForgetsUnreadRevision() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 2, archived: false))
        todoRepo.fetchMembersError = RereadError()
        try await store.archiveMember(memberId: "child", by: "user-1")

        store.resetSession()
        store.familyId = "test-fam"
        store.currentUserId = "user-1"
        store.members = [child(revision: 3, archived: true), makeMember(id: "parent-1", role: .parent, userId: "user-1")]
        try await store.restoreMember(memberId: "child", restoreTodos: false)

        #expect(familyRepo.capturedExpectedMemberRevision == 3, "the signed-out session's failed re-read blocked this restore")
    }

    @Test("a family switch during the re-read does not write the old family's Member")
    @MainActor func familySwitchDuringReread() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 3, archived: true))
        todoRepo.stubbedMembers = [child(revision: 99, archived: false)]
        todoRepo.onFetchMembers = { store.familyId = "other-fam" }

        try await store.restoreMember(memberId: "child", restoreTodos: false)

        #expect(kept(store)?.revision != 99, "the old family's copy was written after a switch")
    }
}
