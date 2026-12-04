import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

extension CustomTodoTwoChildEmulatorTests {
    /// Rules let a client move an operation only out of queued, so re-queueing an acknowledged
    /// one is refused. A read right after that write saw the pending local copy until the refusal
    /// arrived, so the replay step passed or timed out by timing alone. The admin write below is
    /// what a server holds when the same operation is sent again: it is queued once more.
    @MainActor
    func requeueOnServer(_ acknowledged: TodoMutationOperation, context: TwoChildContext) async throws {
        let replay = acknowledged.withServerState(
            state: .queued,
            attemptCount: 0,
            lastErrorCode: nil,
            updatedAt: Date(timeIntervalSince1970: 1_704_067_200)
        )
        let operationRef = context.familyRef.collection("operations").document(acknowledged.id)
        await #expect(throws: (any Error).self) {
            try await operationRef.setData(TodoRepository.operationDocumentData(replay))
        }
        try await ProjectionFixtureSupport(familyId: context.familyId).merge("operations", acknowledged.id, [
            "state": TodoMutationState.queued.rawValue,
            "attempt_count": 0,
            "last_error_code": NSNull()
        ])
    }

    /// Reads one Todo from the server; when it is missing, the failure names every server
    /// Todo, every operation and the Store's IDs, so a one-off failure can be diagnosed from the log.
    @MainActor
    func requireServerTodo(
        _ todoId: String,
        context: TwoChildContext,
        operationId: String
    ) async throws -> [String: Any] {
        let snapshot = try await context.familyRef.collection("todos").document(todoId)
            .getDocument(source: .server)
        if let data = snapshot.data() { return data }
        let todos = try await serverTodos(familyRef: context.familyRef)
            .map { "\($0.key)=\($0.value["status"] as? String ?? "?")" }
            .sorted()
        let operations = try await context.familyRef.collection("operations").getDocuments(source: .server)
            .documents
            .map { document -> String in
                let data = document.data()
                return "\(document.documentID)=\(data["type"] as? String ?? "?")/\(data["state"] as? String ?? "?")"
            }
            .sorted()
        let storeIds = context.store.authoritativeTodos.map(\.id).sorted()
        throw TwoChildMissingServerTodo(
            description: "server Todo \(todoId) is missing (operation \(operationId)); server todos \(todos); "
                + "operations \(operations); store \(storeIds)"
        )
    }
}

private struct TwoChildMissingServerTodo: Error, CustomStringConvertible {
    let description: String
}
