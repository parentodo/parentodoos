import Testing
import Foundation
@testable import Parentodo

/// Pins the Reschedule-bucket contract: a past-window completion is recorded on
/// its actual completion day, its plan window never moves, and every Status
/// number and row in a period derives from the same effective date.
@MainActor
@Suite("Past-window completion — StatusPeriod")
struct PastWindowCompletionStatsTests {

    private func civilDate(byAddingDays days: Int) -> String {
        let calendar = Calendar.current
        let date = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: Date())) ?? Date()
        return String(
            format: "%04d-%02d-%02d",
            calendar.component(.year, from: date),
            calendar.component(.month, from: date),
            calendar.component(.day, from: date)
        )
    }

    private func makePastWindowTodo(id: String, windowStart: String) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            title: "Todo \(id)",
            subjectKindOverride: .family,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowStart,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private func makeStore(_ repo: MockTodoRepository = MockTodoRepository()) -> FamilyDataStore {
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        store.familyId = "test-fam"
        configureActor(store)
        return store
    }

    @Test("a completion recorded today counts in today's period, not the window that ended")
    func pastWindowCompletionCountsInRecordedPeriod() async {
        let store = makeStore()
        let endedWindow = civilDate(byAddingDays: -40)
        let today = civilDate(byAddingDays: 0)
        store.todos = [makePastWindowTodo(id: "past", windowStart: endedWindow)]

        #expect(store.rescheduleItems.map(\.id) == ["past"])

        store.toggleTodo("past", occurredOn: today)
        await Task.yield()

        #expect(store.todos[0].status == .done)
        #expect(store.todos[0].occurredOn == today)
        #expect(store.todos[0].windowStart == endedWindow)
        #expect(store.rescheduleItems.isEmpty)

        #expect(store.completedCount(for: .thisWeek) == 1)
        #expect(store.totalCount(for: .thisWeek) == 1)
        #expect(store.completionPercentage(for: .thisWeek) == 100)

        #expect(store.memberStats(for: .thisWeek).map(\.completed) == [1])
        #expect(store.memberStats(for: .thisWeek).map(\.total) == [1])
        #expect(store.guideStats(for: .thisWeek)["guide-1"]?.completed == 1)
        #expect(store.guideStats(for: .thisWeek)["guide-1"]?.total == 1)
    }

    @Test("a completion with no recorded date keeps counting in its window's period")
    func unrecordedCompletionStaysInWindowPeriod() async {
        let store = makeStore()
        store.todos = [makePastWindowTodo(id: "legacy", windowStart: civilDate(byAddingDays: -40))]

        store.toggleTodo("legacy", occurredOn: nil)
        await Task.yield()

        #expect(store.todos[0].status == .done)
        #expect(store.todos[0].occurredOn == nil)
        #expect(store.completedCount(for: .thisWeek) == 0)
        #expect(store.completedCount(for: .all) == 1)
    }

    @Test("an overdue plan still belongs to its own window")
    func pendingPlanStaysInWindowPeriod() {
        let store = makeStore()
        store.todos = [makePastWindowTodo(id: "plan", windowStart: civilDate(byAddingDays: -40))]

        #expect(store.totalCount(for: .thisWeek) == 0)
        #expect(store.totalCount(for: .all) == 1)
    }
}
