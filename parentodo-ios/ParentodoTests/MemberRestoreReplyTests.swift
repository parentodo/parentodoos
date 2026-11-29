import Foundation
import Testing
@testable import Parentodo

private struct ReplyError: Error {}

@Suite("Member restore trusts the callable reply only when it says restored")
struct MemberRestoreReplyTests {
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

    @MainActor private func archivedStore(
        _ todoRepo: MockTodoRepository,
        _ familyRepo: MockFamilyRepository
    ) async throws -> FamilyDataStore {
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 2, archived: false))
        store.todos = [pendingTodo("t1")]
        todoRepo.stubbedMembers = [child(revision: 3, archived: true)]
        try await store.archiveMember(memberId: "child", by: "user-1")
        return store
    }

    @Test("a replayed restore whose re-read fails shows nothing restored")
    @MainActor func replayWithFailedRereadShowsNothingRestored() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = try await archivedStore(todoRepo, familyRepo)
        familyRepo.restoreMemberReply = .unconfirmed
        familyRepo.onRestoreMember = { todoRepo.fetchMembersError = ReplyError() }

        try await store.restoreMember(memberId: "child", restoreTodos: true)

        #expect(store.membersWithUnreadRevision.contains("child"), "the failed re-read flags the Member")
        #expect(kept(store)?.isArchived == true, "Member shown restored while the server holds it archived")
        #expect(store.todos.first?.status == .archived, "Todo shown restored while the server holds it archived")
        #expect(!store.todosFor(.today).contains { $0.id == "t1" }, "Home lists a server-archived Todo")
        await store.toggleTodo("t1")?.value
        #expect(!todoRepo.toggleCalled, "the user can complete a Todo the server holds archived")
    }

    @Test("a restore the server confirms shows the Member and its Todos restored even when the re-read fails")
    @MainActor func confirmedRestoreWithFailedRereadShowsRestored() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = try await archivedStore(todoRepo, familyRepo)
        familyRepo.restoreMemberReply = .restored
        familyRepo.onRestoreMember = { todoRepo.fetchMembersError = ReplyError() }

        try await store.restoreMember(memberId: "child", restoreTodos: true)

        #expect(store.membersWithUnreadRevision.contains("child"), "the failed re-read flags the Member")
        #expect(kept(store)?.isArchived == false, "the confirmed restore is not shown")
        #expect(store.todos.first?.status == .pending, "the confirmed restore's Todo stays archived")
    }

    @Test("a replayed restore leaves the Todos to the server even when the re-read shows the Member restored")
    @MainActor func replayLeavesTodosToServer() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = try await archivedStore(todoRepo, familyRepo)
        familyRepo.restoreMemberReply = .unconfirmed
        familyRepo.onRestoreMember = { todoRepo.stubbedMembers = [child(revision: 4, archived: false)] }

        try await store.restoreMember(memberId: "child", restoreTodos: true)

        #expect(kept(store)?.isArchived == false, "the server's restored copy is not shown")
        #expect(kept(store)?.revision == 4, "the server's revision is not kept")
        #expect(store.todos.first?.status == .archived, "a replay restored Todos the reply did not confirm")
    }

    @Test("a replayed restore whose re-read shows the Member archived tells the caller nothing was restored")
    @MainActor func replayWithArchivedRereadThrows() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = try await archivedStore(todoRepo, familyRepo)
        familyRepo.restoreMemberReply = .unconfirmed

        await #expect(throws: MemberRestoreError.notRestored, "nothing was restored and no error reached the Settings view") {
            try await store.restoreMember(memberId: "child", restoreTodos: true)
        }

        #expect(familyRepo.restoreMemberCalled, "precondition: the restore was sent")
        #expect(kept(store)?.isArchived == true, "precondition: the re-read shows the Member archived")
        #expect(store.todos.first?.status == .archived, "a Todo the server holds archived is shown restored")
    }

    @Test("a family switch during the pre-read of a flagged Member sends nothing")
    @MainActor func familySwitchDuringPreReadSendsNothing() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 2, archived: false))
        todoRepo.fetchMembersError = ReplyError()
        try await store.archiveMember(memberId: "child", by: "user-1")
        todoRepo.fetchMembersError = nil
        todoRepo.stubbedMembers = [child(revision: 3, archived: true)]
        todoRepo.onFetchMembers = { store.familyId = "other-fam" }

        await #expect(throws: (any Error).self, "restore went ahead after a family switch") {
            try await store.restoreMember(memberId: "child", restoreTodos: true)
        }
        #expect(!familyRepo.restoreMemberCalled, "a stale revision was sent for the old family")
    }

    @Test("a flagged Member the server no longer has sends nothing")
    @MainActor func flaggedMemberGoneFromServerSendsNothing() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(todoRepo, familyRepo, child: child(revision: 2, archived: false))
        todoRepo.fetchMembersError = ReplyError()
        try await store.archiveMember(memberId: "child", by: "user-1")
        todoRepo.fetchMembersError = nil
        todoRepo.stubbedMembers = []

        await #expect(throws: (any Error).self, "restore went ahead for a Member the server lacks") {
            try await store.restoreMember(memberId: "child", restoreTodos: true)
        }
        #expect(!familyRepo.restoreMemberCalled, "an unread revision was sent")
    }

    private func response(_ status: Int) throws -> HTTPURLResponse {
        let url = try #require(URL(string: "https://example.invalid/restoreMember"))
        return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
    }

    private func body(_ json: String) -> Data {
        Data(json.utf8)
    }

    @Test("a reply that says restored and not replayed confirms the restore")
    func replyRestored() throws {
        let reply = try MemberRestoreReply.parse(
            data: body(#"{"result":{"ok":true,"replayed":false,"revision":4,"state":"completed"}}"#),
            response: response(200)
        )
        #expect(reply == .restored)
    }

    @Test("a 2xx reply with ok false is an error")
    func replyNotOk() throws {
        let data = body(#"{"result":{"ok":false,"replayed":false,"revision":4,"state":"failedPermanent"}}"#)
        let ok = try response(200)
        #expect(throws: (any Error).self, "a failed operation was read as a restore") {
            try MemberRestoreReply.parse(data: data, response: ok)
        }
    }

    @Test("a replayed reply does not confirm the restore")
    func replyReplayed() throws {
        let reply = try MemberRestoreReply.parse(
            data: body(#"{"result":{"ok":true,"replayed":true,"revision":3,"state":"completed"}}"#),
            response: response(200)
        )
        #expect(reply == .unconfirmed)
    }

    @Test("a reply body the app cannot read does not confirm the restore", arguments: [
        "", "not json", #"{"result":{}}"#, #"{"ok":true,"replayed":false}"#, #"{"result":{"ok":true}}"#
    ])
    func replyUnreadable(_ json: String) throws {
        let reply = try MemberRestoreReply.parse(data: body(json), response: response(200))
        #expect(reply == .unconfirmed)
    }

    @Test("a non-2xx reply is an error")
    func replyStatusError() throws {
        let data = body(#"{"error":{"status":"FAILED_PRECONDITION","message":"stale_member_revision"}}"#)
        let refused = try response(400)
        #expect(throws: (any Error).self) {
            try MemberRestoreReply.parse(data: data, response: refused)
        }
    }
}
