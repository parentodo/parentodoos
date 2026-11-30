import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore member mutations")
struct FamilyDataStoreMemberMutationTests {
    @Test("FamilyMemberInfo avatarStyle returns correct styles")
    @MainActor func avatarStyles() {
        let mama = FamilyMemberInfo(id: "p1", name: "Mom", role: "parent", gender: "female", isBorn: true, birthDate: nil)
        #expect(mama.avatarStyle == .mama)

        let papa = FamilyMemberInfo(id: "p2", name: "Dad", role: "parent", gender: "male", isBorn: true, birthDate: nil)
        #expect(papa.avatarStyle == .papa)

        let boy = FamilyMemberInfo(id: "c1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: Date())
        #expect(boy.avatarStyle == .toddlerBoy)

        let girl = FamilyMemberInfo(id: "c2", name: "Aki", role: "child", gender: "Girl", isBorn: true, birthDate: Date())
        #expect(girl.avatarStyle == .toddlerGirl)

        let baby = FamilyMemberInfo(id: "c3", name: "Baby", role: "child", gender: "Unknown", isBorn: false, birthDate: nil)
        #expect(baby.avatarStyle == .baby)
    }

    @Test("memberStats falls back to generic member label for unknown member subject")
    @MainActor func memberStatsUnknownMember() {
        let store = FamilyDataStore()
        store.members = []
        store.todos = [makeShiftTodo(id: "t1")]
        let stats = store.memberStats()
        #expect(stats.count == 1)
        #expect(stats.first?.name == "Member")
    }

    @Test("unsubscribeGuide keeps local Todos and clears the pending upgrade")
    @MainActor func unsubscribeGuideArchivesActiveTodos() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        store.activeGuides = [makeGuideRecord(pendingUpgradeTo: 2)]
        store.todos = [
            makeShiftTodo(id: "active", guideId: "guide-doc-1", status: .pending, subscriptionId: "guide-doc-1:m1"),
            makeShiftTodo(id: "done", guideId: "guide-doc-1", status: .done, subscriptionId: "guide-doc-1:m1"),
            makeShiftTodo(id: "other", guideId: "other-guide", status: .pending)
        ]

        try await store.unsubscribeGuide(store.activeGuides[0])

        #expect(repo.unsubscribeGuideCalled)
        #expect(store.activeGuides[0].unsubscribedAt != nil)
        #expect(store.activeGuides[0].pendingUpgradeTo == nil)
        #expect(store.todos.first { $0.id == "active" }?.status == .pending)
        #expect(store.todos.first { $0.id == "done" }?.status == .done)
        #expect(store.todos.first { $0.id == "other" }?.status == .pending)
    }

    @Test("approveGuideUpgrade updates guide version and clears pending upgrade")
    @MainActor func approveGuideUpgradeClearsPendingUpgrade() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        store.activeGuides = [makeGuideRecord(pendingUpgradeTo: 3)]

        try await store.approveGuideUpgrade(store.activeGuides[0])

        #expect(repo.approveGuideUpgradeCalled)
        #expect(repo.capturedApprovedGuideVersion == 3)
        #expect(store.activeGuides[0].guideVersion == 3)
        #expect(store.activeGuides[0].pendingUpgradeTo == nil)
    }

    @Test("archiveMember archives active member todos and preserves terminal history")
    @MainActor func archiveMemberArchivesActiveTodos() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(todoRepo: todoRepo, familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.members = [
            makeMember(),
            makeMember(id: "parent-1", role: .parent, userId: "user-1")
        ]
        store.todos = [
            makeShiftTodo(id: "active", status: .pending, memberId: "m1"),
            makeShiftTodo(id: "done", status: .done, memberId: "m1"),
            makeShiftTodo(id: "other", status: .pending, memberId: "m2")
        ]

        try await store.archiveMember(memberId: "m1", by: "user-1", reason: "memberArchived")

        #expect(familyRepo.archiveMemberCalled)
        #expect(familyRepo.capturedArchivedMemberId == "m1")
        #expect(familyRepo.capturedArchivedByUserId == "user-1")
        #expect(todoRepo.batchUpdateCalled == false)
        #expect(store.members[0].isArchived)
        #expect(store.members[0].archivedBy == "user-1")
        #expect(store.todos.first { $0.id == "active" }?.status == .archived)
        #expect(store.todos.first { $0.id == "active" }?.previousStatus == .pending)
        #expect(store.todos.first { $0.id == "done" }?.status == .archived)
        #expect(store.todos.first { $0.id == "done" }?.previousStatus == .done)
        #expect(store.todos.first { $0.id == "other" }?.status == .pending)
    }

    @Test("restoreMember delegates one server operation without sequential Todo restores")
    @MainActor func restoreMemberDelegatesOneServerOperation() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(todoRepo: todoRepo, familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.currentUserId = "user-1"
        store.members = [
            makeMember(archivedAt: Date()),
            makeMember(id: "parent-1", role: .parent, userId: "user-1")
        ]
        store.todos = [
            makeShiftTodo(
                id: "archived",
                status: .archived,
                memberId: "m1",
                previousStatus: .skipped
            ),
            makeShiftTodo(id: "done", status: .done, memberId: "m1")
        ]

        try await store.restoreMember(memberId: "m1", restoreTodos: true)

        #expect(familyRepo.restoreMemberCalled)
        #expect(familyRepo.capturedRestoredMemberId == "m1")
        #expect(!todoRepo.restoreCalled)
        #expect(store.members[0].isArchived == false)
        #expect(store.todos.first { $0.id == "archived" }?.status == .skipped)
        #expect(store.todos.first { $0.id == "archived" }?.previousStatus == nil)
    }

    @Test("departParent archives self parent through repository")
    @MainActor func departParentArchivesSelfParent() async throws {
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.members = [
            makeMember(id: "parent-1", role: .parent, userId: "user-1")
        ]

        try await store.departParent(memberId: "parent-1", userId: "user-1")

        #expect(familyRepo.departParentCalled)
        #expect(familyRepo.capturedDepartedMemberId == "parent-1")
        #expect(familyRepo.capturedDepartedUserId == "user-1")
        #expect(store.members[0].isArchived)
        #expect(store.familyId == nil)
    }

    @Test("departParent clears the family when another parent remains")
    @MainActor func departParentClearsFamilyWhenAnotherParentRemains() async throws {
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.members = [
            makeMember(id: "parent-1", role: .parent, userId: "user-1"),
            makeMember(id: "parent-2", role: .parent, userId: "user-2")
        ]

        try await store.departParent(memberId: "parent-1", userId: "user-1")

        #expect(store.familyId == nil)
        #expect(store.members.first { $0.id == "parent-1" }?.isArchived == true)
        #expect(store.members.first { $0.id == "parent-2" }?.isArchived == false)
    }

    @Test("departParent refuses a blank family id without calling the repository", arguments: ["", "  ", "\n\t"])
    @MainActor func departParentRefusesBlankFamilyId(blankFamilyId: String) async {
        let familyRepo = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: familyRepo)
        store.familyId = blankFamilyId
        store.members = [
            makeMember(id: "parent-1", role: .parent, userId: "user-1")
        ]

        await #expect(throws: FamilyDataStoreLifecycleError.familyUnavailable) {
            try await store.departParent(memberId: "parent-1", userId: "user-1")
        }

        #expect(!familyRepo.departParentCalled)
        #expect(store.members[0].isArchived == false)
    }

    @Test("a failed departParent keeps the family and the member")
    @MainActor func failedDepartParentKeepsFamily() async {
        let familyRepo = MockFamilyRepository()
        familyRepo.departParentError = FamilyDataStoreLifecycleError.familyUnavailable
        let store = FamilyDataStore(familyRepo: familyRepo)
        store.familyId = "test-fam"
        store.members = [
            makeMember(id: "parent-1", role: .parent, userId: "user-1")
        ]

        await #expect(throws: FamilyDataStoreLifecycleError.familyUnavailable) {
            try await store.departParent(memberId: "parent-1", userId: "user-1")
        }

        #expect(store.familyId == "test-fam")
        #expect(store.members[0].isArchived == false)
    }

}
