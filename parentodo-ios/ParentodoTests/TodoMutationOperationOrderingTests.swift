import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

@Suite("TodoMutationOperation ordering")
struct TodoMutationOperationOrderingTests {
    @Test("operation documents store the client creation timestamp")
    func writingUsesClientTimestamp() {
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let operation = TodoMutationOperation(
            familyId: "family-1",
            todoId: "todo-1",
            payload: .statusTransition(
                TodoStatusTransitionPayload(
                    todoId: "todo-1",
                    from: .pending,
                    to: .done,
                    actorMemberId: "member-1",
                    expectedUpdatedAt: created,
                    occurredOn: nil
                )
            ),
            expectedUpdatedAt: created,
            createdAt: created
        )

        let data = TodoRepository.operationDocumentData(operation)
        let stamp = data["created_at"] as? Timestamp

        #expect(stamp?.dateValue() == created)
    }
}
