import Testing
import Foundation
@testable import Parentodo

// MARK: - FamilyDataStore Shift & Mutation Tests

@Suite("FamilyDataStore Shifts", .serialized, .tags(.integration))
struct FamilyDataStoreShiftTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    private func makeTodo(
        id: String,
        guideId: String? = "g1",
        sortOrder: Int = 1,
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07",
        status: TodoStatus = .open,
        dueAt: Date? = nil,
        memberId: String? = "m1",
        subscriptionId: String? = nil,
        previousStatus: TodoStatus? = nil
    ) -> Todo {
        Todo(
            id: id, guideId: guideId,
            subscriptionId: subscriptionId,
            title: "Todo \(id)",
            subjectKindOverride: memberId == nil ? .family : .member,
            subjectMemberIdOverride: memberId,
            scheduleRule: nil, sortOrder: sortOrder,
            windowStart: windowStart, windowEnd: windowEnd,
            precision: .week, dueAt: dueAt, memo: nil,
            status: status, completedAt: nil,
            taskType: nil, createdAt: nil,
            previousStatus: previousStatus
        )
    }

    private func makeGuideRecord(
        pendingUpgradeTo: Int? = nil,
        unsubscribedAt: Date? = nil
    ) -> GuideRecord {
        GuideRecord(
            id: "guide-doc-1",
            sourceGuideId: "guide-1",
            anchorType: .birthDate,
            guideVersion: 1,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: pendingUpgradeTo,
            subscriptions: [
                GuideSubscription(
                    id: "guide-doc-1:m1",
                    guideId: "guide-1",
                    subjectMemberId: "m1",
                    anchorRef: AnchorRef(memberId: "m1", kind: .birthDate),
                    guideVersion: 1,
                    startedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    unsubscribedAt: unsubscribedAt,
                    pendingUpgradeTo: pendingUpgradeTo
                )
            ]
        )
    }

    private func makeMember(
        id: String = "m1",
        role: MemberRole = .child,
        archivedAt: Date? = nil,
        userId: String? = nil
    ) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: "Member \(id)",
            role: role.rawValue,
            gender: "Boy",
            isBorn: true,
            birthDate: Date(timeIntervalSince1970: 1_700_000_000),
            archivedAt: archivedAt,
            userId: userId
        )
    }

    @MainActor
    private func configureActor(_ store: FamilyDataStore) {
        store.currentUserId = "user-1"
        store.members = [makeMember(id: "parent-1", role: .parent, userId: "user-1")]
    }

    // MARK: - toggleTodo

    @Test("toggleTodo changes status optimistically")
    @MainActor func toggleTodoOptimistic() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeTodo(id: "t1", status: .pending)]

        #expect(store.todos[0].status == .pending)
        store.toggleTodo("t1")
        #expect(store.todos[0].status == .done)
        #expect(store.todos[0].completedAt != nil)
        #expect(store.todos[0].completedBy == "parent-1")

        store.toggleTodo("t1")
        #expect(store.todos[0].status == .pending)
        #expect(store.todos[0].completedAt == nil)
        #expect(store.todos[0].completedBy == nil)
    }

    @Test("toggleTodo rejects legacy open status before repository write")
    @MainActor func toggleTodoRejectsOpenBeforeRepositoryWrite() {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeTodo(id: "t1", status: .open)]

        store.toggleTodo("t1")

        #expect(store.todos[0].status == .open)
        #expect(store.lastError == "Choose a pending or completed Todo before saving this status change.")
        #expect(repo.toggleCalled == false)
    }

    @Test("toggleTodo does nothing for unknown id")
    @MainActor func toggleTodoUnknownId() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeTodo(id: "t1")]

        store.toggleTodo("nonexistent")
        #expect(store.todos[0].status == .open)
    }

    @Test("toggleTodo does nothing without familyId")
    @MainActor func toggleTodoNoFamilyId() {
        let store = FamilyDataStore()
        store.todos = [makeTodo(id: "t1")]

        store.toggleTodo("t1")
        #expect(store.todos[0].status == .open)
    }

    // MARK: - softDeleteTodo

    @Test("softDeleteTodo marks deleted optimistically")
    @MainActor func softDeleteOptimistic() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeTodo(id: "t1")]

        store.softDeleteTodo("t1")
        #expect(store.todos[0].status == .archived)
    }

    @Test("softDeleteTodo does nothing for unknown id")
    @MainActor func softDeleteUnknownId() {
        let store = FamilyDataStore()
        store.familyId = "test-fam"
        store.todos = [makeTodo(id: "t1")]

        store.softDeleteTodo("nonexistent")
        #expect(store.todos[0].status == .open)
    }

    @Test("softDeleteTodo does nothing without familyId")
    @MainActor func softDeleteNoFamilyId() {
        let store = FamilyDataStore()
        store.todos = [makeTodo(id: "t1")]

        store.softDeleteTodo("t1")
        #expect(store.todos[0].status == .open)
    }

    // MARK: - FamilyMemberInfo computed properties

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

    // MARK: - Recompute edge cases

    @Test("recompute handles all-deleted todos")
    @MainActor func recomputeAllDeleted() {
        let store = FamilyDataStore()
        store.todos = [
            makeTodo(id: "t1", status: .deleted),
            makeTodo(id: "t2", status: .deleted)
        ]
        #expect(store.totalCount == 0)
        #expect(store.completedCount == 0)
        #expect(store.deletedCount == 2)
        #expect(store.completionPercentage == 0)
    }

    @Test("recompute handles empty todos")
    @MainActor func recomputeEmpty() {
        let store = FamilyDataStore()
        store.todos = []
        #expect(store.totalCount == 0)
        #expect(store.completionPercentage == 0)
        #expect(store.completionRatio == 0)
    }

    @Test("todosFor returns empty for unpopulated category")
    @MainActor func todosForEmpty() {
        let store = FamilyDataStore()
        store.todos = []
        #expect(store.todosFor(.today).isEmpty)
        #expect(store.todosFor(.future).isEmpty)
        #expect(store.rescheduleItems.isEmpty)
    }

    // MARK: - memberStats edge cases

    @Test("memberStats returns empty when no todos")
    @MainActor func memberStatsEmpty() {
        let store = FamilyDataStore()
        store.members = [
            FamilyMemberInfo(id: "m1", name: "Yu", role: "child", gender: "Boy", isBorn: true, birthDate: nil)
        ]
        store.todos = []
        #expect(store.memberStats().isEmpty)
    }

    @Test("memberStats falls back to generic member label for unknown member subject")
    @MainActor func memberStatsUnknownMember() {
        let store = FamilyDataStore()
        store.members = []
        store.todos = [makeTodo(id: "t1")]
        let stats = store.memberStats()
        #expect(stats.count == 1)
        #expect(stats.first?.name == "Member")
    }

    // MARK: - Lifecycle actions

    @Test("unsubscribeGuide archives active todos and clears pending upgrade locally")
    @MainActor func unsubscribeGuideArchivesActiveTodos() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        store.activeGuides = [makeGuideRecord(pendingUpgradeTo: 2)]
        store.todos = [
            makeTodo(id: "active", guideId: "guide-doc-1", status: .pending, subscriptionId: "guide-doc-1:m1"),
            makeTodo(id: "done", guideId: "guide-doc-1", status: .done, subscriptionId: "guide-doc-1:m1"),
            makeTodo(id: "other", guideId: "other-guide", status: .pending)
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
            makeTodo(id: "active", status: .pending, memberId: "m1"),
            makeTodo(id: "done", status: .done, memberId: "m1"),
            makeTodo(id: "other", status: .pending, memberId: "m2")
        ]

        try await store.archiveMember(memberId: "m1", by: "user-1", reason: "memberArchived")

        #expect(familyRepo.archiveMemberCalled)
        #expect(familyRepo.capturedArchivedMemberId == "m1")
        #expect(familyRepo.capturedArchivedByUserId == "user-1")
        #expect(todoRepo.batchUpdateCalled)
        #expect(todoRepo.capturedBatchUpdates.map(\.todoId) == ["active"])
        #expect(
            todoRepo.capturedBatchUpdates.first?.fields["previous_status"] as? String
                == TodoStatus.pending.rawValue
        )
        #expect(todoRepo.capturedActorMemberId == "parent-1")
        #expect(store.members[0].isArchived)
        #expect(store.members[0].archivedBy == "user-1")
        #expect(store.todos.first { $0.id == "active" }?.status == .archived)
        #expect(store.todos.first { $0.id == "active" }?.previousStatus == .pending)
        #expect(store.todos.first { $0.id == "done" }?.status == .done)
        #expect(store.todos.first { $0.id == "other" }?.status == .pending)
    }

    @Test("restoreMember restores archived member todos to stored previous status")
    @MainActor func restoreMemberRestoresArchivedTodos() async throws {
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
            makeTodo(
                id: "archived",
                status: .archived,
                memberId: "m1",
                previousStatus: .skipped
            ),
            makeTodo(id: "done", status: .done, memberId: "m1")
        ]

        try await store.restoreMember(memberId: "m1", restoreTodos: true)

        #expect(familyRepo.restoreMemberCalled)
        #expect(familyRepo.capturedRestoredMemberId == "m1")
        #expect(todoRepo.batchUpdateCalled)
        #expect(todoRepo.capturedBatchUpdates.map(\.todoId) == ["archived"])
        #expect(
            todoRepo.capturedBatchUpdates.first?.fields["status"] as? String
                == TodoStatus.skipped.rawValue
        )
        #expect(todoRepo.capturedActorMemberId == "parent-1")
        #expect(store.members[0].isArchived == false)
        #expect(store.todos.first { $0.id == "archived" }?.status == .skipped)
        #expect(store.todos.first { $0.id == "archived" }?.previousStatus == nil)
        #expect(store.todos.first { $0.id == "done" }?.status == .done)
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
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
