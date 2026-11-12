import Foundation
import Testing
@testable import Parentodo

@Suite("Stale Todo race alerts")
struct TodoStaleRaceAlertTests {
    @Test("losing status write throws .stale once and stays terminal")
    @MainActor func losingStatusWriteThrowsStaleOnceAndStaysTerminal() async throws {
        let mapped = TodoRepository.clientLifecycleError(
            TodoClientLifecycleTransactionError.invalidStatusTransition,
            target: .transition(.done)
        )
        #expect(mapped as? TodoLifecycleAPIError == .stale)

        #expect(!TodoMutationErrorCode.stale.isRetryable)
        #expect(TodoMutationTerminalMapper.map(.stale) == .reject(.stale))

        let api = StaleServerMutationAPI()
        let repository = TodoRepository(serverMutationAPI: api)
        let operation = TodoMutationOperation(
            familyId: "test-fam",
            actorUID: "user-1",
            payload: .scheduleShift(
                TodoScheduleShiftPayload(
                    targetTodoId: "todo-1",
                    offset: DateComponents(day: 1),
                    affectedTodoIds: ["todo-1"],
                    actorMemberId: "parent-1",
                    expectedUpdatedAtByTodoId: ["todo-1": Date(timeIntervalSince1970: 1_704_067_200)]
                )
            )
        )

        await #expect(throws: TodoLifecycleAPIError.stale) {
            _ = try await repository.replay(operation)
        }
        #expect(api.applyCount == 1, "a stale rejection must not be replayed again")
    }

    @Test("a rejected status write alerts once and not again after a session reset")
    @MainActor func rejectedStatusWriteAlertsOnceAndNotAfterSessionReset() async throws {
        let repository = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        let rejected = makeRejectedStatusTransition()
        let catalogMessage = AppStrings.family(
            "store.todo.error.stale",
            defaultValue: "__missing store.todo.error.stale__"
        )
        #expect(catalogMessage != "__missing store.todo.error.stale__",
                "the alert wording must come from the string catalog")
        #expect(catalogMessage != (TodoLifecycleAPIError.stale.localizedDescription),
                "the alert must use the Todo catalog wording, not the transport error")

        try await store.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        repository.emitOperations([])
        repository.emitOperations([rejected])

        #expect(store.mutationError == catalogMessage)
        #expect(store.lastError == catalogMessage)
        #expect(repository.drainOperationsCallCount == 0)

        store.mutationError = nil
        store.lastError = nil
        repository.emitOperations([rejected])
        #expect(store.mutationError == nil, "a repeated snapshot must not repeat the alert")

        store.resetSession()
        try await store.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        repository.emitOperations([rejected])

        #expect(store.mutationError == nil, "the queue history must not re-alert after a session reset")
        #expect(store.lastError == nil)
    }

    private func makeRejectedStatusTransition() -> TodoMutationOperation {
        let createdAt = Date(timeIntervalSince1970: 1_704_067_200)
        return TodoMutationOperation(
            id: "operation-race-stale",
            familyId: "test-fam",
            todoId: "todo-1",
            payload: .statusTransition(
                TodoStatusTransitionPayload(
                    todoId: "todo-1",
                    from: .pending,
                    to: .done,
                    actorMemberId: "parent-1",
                    expectedUpdatedAt: createdAt
                )
            ),
            expectedUpdatedAt: createdAt,
            actorUID: "user-1",
            createdAt: createdAt
        ).withServerState(
            state: .rejected,
            attemptCount: 1,
            lastErrorCode: .stale,
            updatedAt: createdAt.addingTimeInterval(60)
        )
    }
}

@MainActor
private final class StaleServerMutationAPI: TodoServerMutationAPI {
    private(set) var applyCount = 0

    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        applyCount += 1
        throw TodoLifecycleAPIError.stale
    }
}
