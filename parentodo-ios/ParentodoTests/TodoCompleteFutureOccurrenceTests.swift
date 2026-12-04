import Foundation
import Testing
@testable import Parentodo

/// SR-090 (Q-06, owner decision 2026-11-22): a completion's occurred_on may be today at most, read on the device's
/// civil day. A past date is allowed however long before the window it is.
@Suite("FamilyDataStore.toggleTodo — occurred_on after today is refused")
@MainActor
struct TodoCompleteFutureOccurrenceTests {
    @Test("Complete with occurred_on tomorrow is refused before any write and the Todo stays pending")
    func completeWithTomorrowIsRefused() async {
        let (store, repo) = makeStore(today: "2026-06-01")

        await store.toggleTodo("t1", occurredOn: "2026-06-02")?.value

        #expect(!repo.toggleCalled)
        #expect(store.lastError != nil)
        #expect(store.todos.first?.status == .pending)
        #expect(store.todos.first?.occurredOn == nil)
    }

    @Test("Complete records occurred_on today, a past day, or none", arguments: ["2026-06-01", "2025-01-15", nil])
    func completeUpToTodayIsRecorded(_ occurredOn: String?) async {
        let (store, repo) = makeStore(today: "2026-06-01")

        await store.toggleTodo("t1", occurredOn: occurredOn)?.value

        #expect(repo.toggleCalled)
        #expect(store.lastError == nil)
        #expect(store.todos.first?.status == .done)
        #expect(store.todos.first?.occurredOn == occurredOn)
    }

    private func makeStore(today: String) -> (FamilyDataStore, MockTodoRepository) {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository(), clock: fixedNow(today)
        )
        seedActor(in: store)
        store.todos = [makeScheduleEditTodo(id: "t1", windowStart: "2026-06-10", windowEnd: "2026-06-16")]
        return (store, repo)
    }
}
