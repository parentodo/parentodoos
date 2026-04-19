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
        dueAt: Date? = nil
    ) -> Todo {
        Todo(
            id: id, guideId: guideId, guideItemId: guideId != nil ? "gi1" : nil,
            title: "Todo \(id)", assignedMemberId: "m1",
            scheduleRule: nil, userDeltaDays: 0, sortOrder: sortOrder,
            windowStart: windowStart, windowEnd: windowEnd,
            precision: .week, dueAt: dueAt, memo: nil,
            status: status, completedAt: nil,
            taskType: nil, createdAt: nil
        )
    }

    // MARK: - toggleTodo

    @Test("toggleTodo changes status optimistically")
    @MainActor func toggleTodoOptimistic() {
        let store = FamilyDataStore()
        store.familyId = "test-fam"
        store.todos = [makeTodo(id: "t1")]

        #expect(store.todos[0].status == .open)
        store.toggleTodo("t1")
        #expect(store.todos[0].status == .done)

        store.toggleTodo("t1")
        #expect(store.todos[0].status == .open)
    }

    @Test("toggleTodo does nothing for unknown id")
    @MainActor func toggleTodoUnknownId() {
        let store = FamilyDataStore()
        store.familyId = "test-fam"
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

    @Test("softDeleteTodo sets status to deleted optimistically")
    @MainActor func softDeleteOptimistic() {
        let store = FamilyDataStore()
        store.familyId = "test-fam"
        store.todos = [makeTodo(id: "t1")]

        store.softDeleteTodo("t1")
        #expect(store.todos[0].status == .deleted)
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

    @Test("memberStats falls back to Family for unknown or nil member")
    @MainActor func memberStatsUnknownMember() {
        let store = FamilyDataStore()
        store.members = []
        store.todos = [makeTodo(id: "t1")]
        let stats = store.memberStats()
        #expect(stats.count == 1)
        #expect(stats.first?.name == "Family")
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
