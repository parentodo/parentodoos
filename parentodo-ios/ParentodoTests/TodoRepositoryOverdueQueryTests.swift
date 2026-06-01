import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository overdue query")
struct TodoRepositoryOverdueQueryTests {

    @Test("storage query contract matches the indexed Firestore shape")
    func storageQueryContractMatchesIndexContract() {
        let query = OverduePendingTodoQuery(today: "2026-06-10")
        let storageQuery = TodoRepositoryOverdueStorageQuery(overdueQuery: query)

        #expect(OverduePendingTodoQuery.statusField == "status")
        #expect(OverduePendingTodoQuery.windowEndField == "window_end")
        #expect(query.statusValue == TodoStatus.pending.rawValue)
        #expect(storageQuery.statusField == "status")
        #expect(storageQuery.statusValue == TodoStatus.pending.rawValue)
        #expect(storageQuery.windowEndField == "window_end")
        #expect(storageQuery.windowEndUpperBound == "2026-06-10")
        #expect(storageQuery.orderByField == "window_end")
        #expect(storageQuery.source == FirestoreSource.server)
    }

    @Test("query returns only pending todos whose windowEnd is before today")
    func queryFiltersStatusAndWindowEndBoundary() {
        let today = "2026-06-10"
        let query = OverduePendingTodoQuery(today: today)
        let todos = [
            makeTodo(id: "pending-overdue", windowStart: "2026-06-01", windowEnd: "2026-06-09", status: .pending),
            makeTodo(id: "pending-ends-today", windowStart: "2026-06-01", windowEnd: today, status: .pending),
            makeTodo(id: "pending-future", windowStart: "2026-06-11", windowEnd: "2026-06-12", status: .pending),
            makeTodo(id: "done-overdue", windowStart: "2026-06-01", windowEnd: "2026-06-09", status: .done),
            makeTodo(id: "skipped-overdue", windowStart: "2026-06-01", windowEnd: "2026-06-09", status: .skipped),
            makeTodo(id: "archived-overdue", windowStart: "2026-06-01", windowEnd: "2026-06-09", status: .archived),
            makeTodo(id: "deleted-overdue", windowStart: "2026-06-01", windowEnd: "2026-06-09", status: .deleted),
            makeTodo(id: "legacy-open-overdue", windowStart: "2026-06-01", windowEnd: "2026-06-09", status: .open),
            makeTodo(id: "started-before-today", windowStart: "2026-06-01", windowEnd: today, status: .pending)
        ]

        let result = query.apply(to: todos)

        #expect(result.map(\.id) == ["pending-overdue"])
        #expect(result.allSatisfy { $0.status == .pending })
        #expect(result.allSatisfy { $0.windowEnd < today })
    }

    @Test("query orders overdue pending todos by windowEnd")
    func queryOrdersByWindowEnd() {
        let query = OverduePendingTodoQuery(today: "2026-06-10")
        let todos = [
            makeTodo(id: "later", windowStart: "2026-06-01", windowEnd: "2026-06-09", status: .pending),
            makeTodo(id: "earlier", windowStart: "2026-05-01", windowEnd: "2026-05-15", status: .pending),
            makeTodo(id: "middle", windowStart: "2026-05-20", windowEnd: "2026-05-31", status: .pending)
        ]

        #expect(query.apply(to: todos).map(\.id) == ["earlier", "middle", "later"])
    }

    private func makeTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        status: TodoStatus
    ) -> Todo {
        Todo(
            id: id,
            guideId: nil,
            title: id,
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
