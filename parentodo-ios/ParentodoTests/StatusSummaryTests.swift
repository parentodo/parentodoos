import Foundation
import Testing
@testable import Parentodo

@MainActor
@Suite("Status summary values")
struct StatusSummaryTests {
    private func store(done: Int, pending: Int, archived: Int = 0) -> FamilyDataStore {
        let today = Date().isoDateString
        func todo(_ id: String, _ status: TodoStatus) -> Todo {
            Todo(
                id: id, guideId: nil, title: id, scheduleRule: nil, sortOrder: 0,
                windowStart: today, windowEnd: today, precision: .day, dueAt: nil, memo: nil,
                status: status, completedAt: nil, taskType: nil, createdAt: nil
            )
        }
        let store = FamilyDataStore()
        store.todos = (0..<done).map { todo("d\($0)", .done) }
            + (0..<pending).map { todo("p\($0)", .pending) }
            + (0..<archived).map { todo("a\($0)", .archived) }
        return store
    }

    @Test(
        "the percentage rounds to the nearest whole percent",
        arguments: [(13, 2, 87), (1, 7, 13), (2, 1, 67), (1, 3, 25)]
    )
    func percentageRounds(done: Int, pending: Int, expected: Int) {
        let store = store(done: done, pending: pending)
        #expect(store.statusSummary(for: .all).percentage == expected)
        #expect(store.completionPercentage(for: .all) == expected)
    }

    @Test("100 percent only when every Todo is done, 0 percent only when none is")
    func percentageNeverOverstates() {
        #expect(store(done: 199, pending: 1).statusSummary(for: .all).percentage == 99)
        #expect(store(done: 1, pending: 299).statusSummary(for: .all).percentage == 1)
        #expect(store(done: 15, pending: 0).statusSummary(for: .all).percentage == 100)
        #expect(store(done: 0, pending: 0).statusSummary(for: .all).percentage == 0)
    }

    @Test("archived Todos show as a count alone, outside the completed fraction")
    func archivedIsACountNotAFraction() {
        let summary = store(done: 13, pending: 2, archived: 20).statusSummary(for: .all)
        #expect(summary.completedValue == "13/15")
        #expect(summary.archivedValue == "20")
    }
}
