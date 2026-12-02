import Foundation
import Testing
@testable import Parentodo

/// D7 r1 (lead call: schedule integrity). commitChainShift refuses a shift whose op doc is already rejected with
/// failed-precondition operation_terminal. The rejection had its own report, so the store rolls back and shows nothing.
/// SyncDefectD7DrainTests pins the drain side.
@Suite("Chain shift answered operation_terminal", .serialized)
struct ChainShiftOperationTerminalTests {
    @Test("chain shift answered operation_terminal rolls back with no error for the user")
    @MainActor func chainShiftOperationTerminalRollsBackSilently() async throws {
        let repo = MockTodoRepository()
        repo.chainShiftTransactionError = TodoLifecycleErrorClassifier.classify(
            data: Data(SyncDefectD7DrainTests.terminalReply.utf8), status: 400
        )
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        store.currentUserId = "user-1"
        store.members = [FamilyMemberInfo(
            id: "parent-1", name: "Parent", role: MemberRole.parent.rawValue, gender: "female",
            isBorn: true, birthDate: nil, userId: "user-1"
        )]
        store.todos = [pendingTodo(id: "first", day: "2026-04-01"), pendingTodo(id: "second", day: "2026-04-03")]

        await store.applyShiftWithChain(todoId: "first", offset: DateComponents(day: 2))
        // Yields, not a clock: the rollback lands after the repository call returns.
        for _ in 0..<10_000 where !(repo.chainShiftTransactionCalled
            && store.todos.map(\.windowStart) == ["2026-04-01", "2026-04-03"]) {
            await Task.yield()
        }

        #expect(repo.chainShiftTransactionCalled)
        #expect(store.todos.map(\.windowStart) == ["2026-04-01", "2026-04-03"], "the optimistic move is rolled back")
        #expect(store.lastError == nil, "the op was already rejected and reported; no second error")
    }
}

private func pendingTodo(id: String, day: String) -> Todo {
    Todo(
        id: id, guideId: "guide-1", subscriptionId: "sub-1", title: "Todo \(id)",
        scheduleRule: ScheduleRule(distance: DateComponents(day: 0), minIntervalFromPrevious: nil),
        sortOrder: 0, windowStart: day, windowEnd: day, precision: .day, dueAt: nil, memo: nil,
        status: .pending, updatedAt: nil, completedAt: nil, taskType: nil, createdAt: nil
    )
}
