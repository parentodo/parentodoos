import Foundation
@preconcurrency import FirebaseFirestore

struct TodoRepositoryOverdueStorageQuery {
    let statusField = OverduePendingTodoQuery.statusField
    let statusValue: String
    let windowEndField = OverduePendingTodoQuery.windowEndField
    let windowEndUpperBound: String
    let orderByField = OverduePendingTodoQuery.windowEndField
    let source = FirestoreSource.server

    init(overdueQuery: OverduePendingTodoQuery) {
        self.statusValue = overdueQuery.statusValue
        self.windowEndUpperBound = overdueQuery.today
    }
}

extension TodoRepository {
    /// Fetch the MI-04 rescheduling panel contract directly:
    /// pending todos whose window_end is before today, ordered by window_end.
    func fetchOverduePendingTodos(familyId: String, today: String) async throws -> [Todo] {
        let overdueQuery = OverduePendingTodoQuery(today: today)
        let storageQuery = TodoRepositoryOverdueStorageQuery(overdueQuery: overdueQuery)
        let snapshot = try await db.collection("family").document(familyId)
            .collection("todos")
            .whereField(storageQuery.statusField, isEqualTo: storageQuery.statusValue)
            .whereField(storageQuery.windowEndField, isLessThan: storageQuery.windowEndUpperBound)
            .order(by: storageQuery.orderByField)
            .getDocuments(source: storageQuery.source)

        let result: [Todo] = snapshot.documents.compactMap { doc -> Todo? in
            guard let todo = todoFromDocument(doc), overdueQuery.matches(todo) else { return nil }
            return todo
        }
        CrashLogger.debugLog("[TodoRepo] fetchOverduePendingTodos: \(result.count)/\(snapshot.documents.count) docs")
        return result
    }
}
