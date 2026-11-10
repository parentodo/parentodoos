import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore operation failure mapping")
struct FamilyDataStoreFailureMappingTests {
    @Test("operation failure mapping keeps retryable codes queued and rejects terminal codes")
    func operationFailureMappingKeepsRetryableCodesQueuedAndRejectsTerminalCodes() {
        let retryable: [TodoMutationErrorCode] = [.network, .server]
        let terminal: [TodoMutationErrorCode] = [
            .stale, .schema, .unauthenticated, .invalidRequest,
            .permissionDenied, .notFound
        ]

        for code in retryable {
            #expect(code.isRetryable)
            #expect(TodoMutationTerminalMapper.map(code) == .remainQueued(code))
        }
        for code in terminal {
            #expect(!code.isRetryable)
            #expect(TodoMutationTerminalMapper.map(code) == .reject(code))
        }
    }

    @Test("operation failure state preserves retry and terminal metadata")
    func operationFailureStatePreservesRetryAndTerminalMetadata() {
        let queued = makeGuideOperation()
        let retryUpdatedAt = Date(timeIntervalSince1970: 1_704_067_210)
        let retrying = queued.withServerState(
            state: .queued,
            attemptCount: 3,
            lastErrorCode: .network,
            updatedAt: retryUpdatedAt
        )
        let rejectedUpdatedAt = Date(timeIntervalSince1970: 1_704_067_220)
        let rejected = retrying.withServerState(
            state: .rejected,
            attemptCount: retrying.attemptCount,
            lastErrorCode: .stale,
            updatedAt: rejectedUpdatedAt
        )

        #expect(retrying.state == .queued)
        #expect(retrying.attemptCount == 3)
        #expect(retrying.lastErrorCode == .network)
        #expect(retrying.updatedAt == retryUpdatedAt)
        #expect(retrying.isValidForPersistence)

        #expect(rejected.state == .rejected)
        #expect(rejected.attemptCount == 3)
        #expect(rejected.lastErrorCode == .stale)
        #expect(rejected.updatedAt == rejectedUpdatedAt)
        #expect(rejected.createdAt == queued.createdAt)
        #expect(rejected.payload == queued.payload)
        #expect(rejected.isValidForPersistence)
    }

    @Test("Firebase NSError failures remain retryable operation mappings")
    @MainActor func firebaseNSErrorFailuresRemainRetryableOperationMappings() async {
        let client = TodoLifecycleAPIClientRepository(
            session: .shared,
            bearerTokenProvider: {
                throw NSError(
                    domain: "FIRFirestoreErrorDomain",
                    code: 14,
                    userInfo: [NSLocalizedDescriptionKey: "The service is unavailable."]
                )
            },
            baseURL: URL(string: "https://example.invalid")!,
            databaseID: "test-database"
        )

        do {
            _ = try await client.call("transitionTodoStatus", [:])
            Issue.record("Expected Firebase NSError to be mapped to a lifecycle error")
        } catch let error as TodoLifecycleAPIError {
            guard case .network = error else {
                Issue.record("Expected Firebase NSError to map to a retryable network error")
                return
            }
            #expect(TodoMutationTerminalMapper.map(.network) == .remainQueued(.network))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("retryable failures retain projection while terminal failures roll it back")
    @MainActor func retryableFailureRetainsProjectionWhileTerminalFailureRollsItBack() async throws {
        let repository = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        let queued = makeGuideOperation(id: "operation-retry")
        let retrying = queued.withServerState(
            state: .queued,
            attemptCount: 2,
            lastErrorCode: .server,
            updatedAt: Date(timeIntervalSince1970: 1_704_067_210)
        )
        let rejected = retrying.withServerState(
            state: .rejected,
            attemptCount: retrying.attemptCount,
            lastErrorCode: .stale,
            updatedAt: Date(timeIntervalSince1970: 1_704_067_220)
        )
        let projectedTodo = try #require(queued.guideCreatePayload?.todos.first)

        try await store.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        repository.emitOperations([retrying])
        #expect(store.todos.map(\.id) == [projectedTodo.id])
        #expect(store.lastError == nil)

        repository.emitOperations([rejected])
        #expect(store.todos.isEmpty)
        #expect(store.lastError == "The Guide was not added because the family data changed.")
    }

    @Test("terminal operation alerts map each code and deduplicate repeated rollbacks")
    @MainActor func terminalOperationAlertsMapEachCodeAndDeduplicateRepeatedRollbacks() async throws {
        let repository = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        let terminalCases: [(TodoMutationErrorCode, String)] = [
            (.stale, "The Guide was not added because the family data changed."),
            (.invalidRequest, "The Guide could not be added."),
            (.schema, "The Guide could not be added."),
            (.permissionDenied, "The Guide was not added because permission was denied."),
            (.notFound, "The Guide could not be added because its data is no longer available."),
            (.unauthenticated, "The Guide was not added because you are signed out.")
        ]
        var firstRejected: TodoMutationOperation?
        var lastMessage = ""

        try await store.prepareFamilyContext(familyId: "test-fam", uid: "user-1")
        for (index, terminalCase) in terminalCases.enumerated() {
            let queued = makeGuideOperation(id: "operation-terminal-\(index)")
            let rejected = queued.withServerState(
                state: .rejected,
                attemptCount: index + 1,
                lastErrorCode: terminalCase.0,
                updatedAt: Date(timeIntervalSince1970: 1_704_067_200 + Double(index))
            )

            repository.emitOperations([queued])
            #expect(store.todos.count == 1)

            repository.emitOperations([rejected])
            #expect(store.todos.isEmpty)
            #expect(store.lastError == terminalCase.1)

            if index == 0 { firstRejected = rejected }
            lastMessage = terminalCase.1
        }

        let first = try #require(firstRejected)
        repository.emitOperations([first])
        #expect(store.lastError == lastMessage)
    }

    @Test("a rejected lifecycle operation maps to Todo wording, not Guide wording")
    func rejectedLifecycleOperationMapsToTodoWording() {
        let lifecycle = TodoMutationOperation(
            familyId: "f",
            actorUID: "user",
            payload: .softDeleteTodo(
                TodoLifecyclePayload(
                    todoId: "todo-1",
                    actorMemberId: "member-1",
                    expectedUpdatedAt: Date(timeIntervalSince1970: 1_704_067_200)
                )
            )
        ).withServerState(
            state: .rejected,
            attemptCount: 1,
            lastErrorCode: .stale,
            updatedAt: Date(timeIntervalSince1970: 1_704_067_300)
        )
        let guide = makeGuideOperation(state: .rejected, errorCode: .stale)

        #expect(FamilyDataStore.terminalOperationKey(for: lifecycle).key.hasPrefix("store.todo.error."))
        #expect(FamilyDataStore.terminalOperationKey(for: guide).key.hasPrefix("store.guide.error."))
    }

}
