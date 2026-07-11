import Foundation
import Testing
@testable import Parentodo

@Suite("TodoRepository mutation contract", .serialized, .tags(.integration))
struct TodoRepositoryMutationContractTests {
    @Test("status mutations are queued before replay and replay uses the frozen operation")
    @MainActor
    func statusMutationIsQueuedBeforeReplay() async throws {
        let store = try makeStore()
        let api = RecordingMutationAPI()
        let repo = TodoRepository(mutationStore: store, serverMutationAPI: api)
        let expectedUpdatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let payload = TodoMutationPayload.statusTransition(
            TodoStatusTransitionPayload(
                from: .pending,
                to: .done,
                actorMemberId: "member-1",
                expectedUpdatedAt: expectedUpdatedAt
            )
        )

        let frozen = try store.appendAtomically(
            familyId: "family-1",
            todoId: "todo-1",
            payload: payload,
            expectedUpdatedAt: expectedUpdatedAt
        )
        let persisted = try #require(try repo.nextQueuedMutation(
            familyId: frozen.familyId,
            todoId: frozen.todoId
        ))
        #expect(persisted.id == frozen.id)
        #expect(persisted.sequence == frozen.sequence)
        #expect(persisted.payload == frozen.payload)
        #expect(persisted.expectedUpdatedAt == frozen.expectedUpdatedAt)
        #expect(persisted.state == .queued)

        _ = try await repo.replay(frozen)
        let applied = try #require(api.appliedOperations.first)
        #expect(api.appliedOperations.count == 1)
        #expect(applied.id == frozen.id)
        #expect(applied.sequence == frozen.sequence)
        #expect(applied.payload == frozen.payload)
        #expect(applied.expectedUpdatedAt == frozen.expectedUpdatedAt)
        #expect(applied.state == .inFlight)
    }

    @Test("successful replay acknowledges and persists the exact frozen result")
    @MainActor
    func successfulReplayAcknowledgesFrozenResult() async throws {
        let store = try makeStore()
        let api = RecordingMutationAPI()
        let repo = TodoRepository(mutationStore: store, serverMutationAPI: api)
        let operation = try appendStatusMutation(to: store, familyId: "family-2", todoId: "todo-2")
        let result = TodoMutationResult(
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            activityId: "activity-1",
            acknowledgedAt: Date(timeIntervalSince1970: 1_700_000_101)
        )
        api.result = result

        let replayed = try await repo.replay(operation)
        let persisted = try #require(try store.operation(id: operation.id))
        #expect(replayed == result)
        #expect(persisted.state == .acknowledged)
        #expect(persisted.result == result)
        #expect(persisted.id == operation.id)
    }

    @Test("transport failure requeues the frozen operation for replay")
    @MainActor
    func transportFailureRequeuesOperation() async throws {
        let store = try makeStore()
        let api = RecordingMutationAPI()
        let repo = TodoRepository(mutationStore: store, serverMutationAPI: api)
        let operation = try appendStatusMutation(to: store, familyId: "family-3", todoId: "todo-3")
        api.error = TransportFailure.offline

        await #expect(throws: TransportFailure.self) {
            try await repo.replay(operation)
        }

        let requeued = try #require(try repo.nextReadyMutation(
            familyId: operation.familyId,
            now: Date().addingTimeInterval(3)
        ))
        #expect(requeued.id == operation.id)
        #expect(requeued.state == .queued)
        #expect(requeued.lastError?.contains("offline") == true)
        let applied = try #require(api.appliedOperations.first)
        #expect(api.appliedOperations.count == 1)
        #expect(applied.id == operation.id)
        #expect(applied.sequence == operation.sequence)
        #expect(applied.payload == operation.payload)
        #expect(applied.expectedUpdatedAt == operation.expectedUpdatedAt)
        #expect(applied.state == .inFlight)
    }
    @Test("retry timer wakes the drain without another enqueue")
    @MainActor
    func retryTimerWakesAndDrainsQueuedOperation() async throws {
        let store = try makeStore()
        let api = RecordingMutationAPI()
        let repo = TodoRepository(mutationStore: store, serverMutationAPI: api)
        let sleeperProbe = RetrySleeperProbe()
        repo.mutationRetryClock = { Date(timeIntervalSince1970: 0) }
        repo.mutationRetrySleeper = { nanoseconds in
            await sleeperProbe.sleep(nanoseconds: nanoseconds)
        }
        let operation = try appendStatusMutation(
            to: store,
            familyId: "family-retry-timer",
            todoId: "todo-retry-timer"
        )
        try store.retry(id: operation.id, code: "offline", retryAt: Date.distantPast)
        repo.scheduleMutationRetry(
            familyId: operation.familyId,
            retryAt: Date(timeIntervalSince1970: 1)
        )
        await sleeperProbe.waitForCall()
        #expect(await sleeperProbe.requestedNanoseconds == 1_000_000_000)
        #expect(api.appliedOperations.isEmpty)
        await sleeperProbe.release()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while try store.operation(id: operation.id)?.state != .acknowledged,
              ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(await sleeperProbe.calls == 1)
        #expect(api.appliedOperations.map(\.id) == [operation.id])
        #expect(try store.operation(id: operation.id)?.state == .acknowledged)
    }
    @Test("typed replay failures persist retry and dead-letter states")
    @MainActor
    func typedReplayFailuresPersistStates() async throws {
        let retryStore = try makeStore()
        let retryAPI = RecordingMutationAPI()
        let retryRepo = TodoRepository(mutationStore: retryStore, serverMutationAPI: retryAPI)
        let retryOperation = try appendStatusMutation(
            to: retryStore,
            familyId: "family-retry",
            todoId: "todo-retry"
        )
        retryAPI.error = TodoLifecycleAPIError.server("unavailable")

        await #expect(throws: TodoLifecycleAPIError.self) {
            try await retryRepo.replay(retryOperation)
        }
        let retried = try #require(try retryStore.operation(id: retryOperation.id))
        #expect(retried.state == .queued)
        #expect(retried.lastErrorCode == "unavailable")
        #expect(retried.nextRetryAt > retryOperation.nextRetryAt)

        let permanentStore = try makeStore()
        let permanentAPI = RecordingMutationAPI()
        let permanentRepo = TodoRepository(
            mutationStore: permanentStore,
            serverMutationAPI: permanentAPI
        )
        let permanentOperation = try appendStatusMutation(
            to: permanentStore,
            familyId: "family-permanent",
            todoId: "todo-permanent"
        )
        permanentAPI.error = TodoLifecycleAPIError.invalidRequest("invalid-transition")

        await #expect(throws: TodoLifecycleAPIError.self) {
            try await permanentRepo.replay(permanentOperation)
        }
        let deadLetter = try #require(try permanentStore.operation(id: permanentOperation.id))
        #expect(deadLetter.state == .deadLetter)
        #expect(deadLetter.lastError == "invalid-transition")
    }

    @Test("stale replay dead-letters and refetches the authoritative family")
    @MainActor
    func staleReplayRefetchesAuthoritativeFamily() async throws {
        let store = try makeStore()
        let api = RecordingMutationAPI()
        let repo = TodoRepository(mutationStore: store, serverMutationAPI: api)
        let operation = try appendStatusMutation(
            to: store,
            familyId: "family-stale",
            todoId: "todo-stale"
        )
        var refetchedFamilyId: String?
        repo.mutationConflictRefetch = { refetchedFamilyId = $0 }
        api.error = TodoLifecycleAPIError.stale

        await #expect(throws: TodoLifecycleAPIError.self) {
            try await repo.replay(operation)
        }

        let deadLetter = try #require(try store.operation(id: operation.id))
        #expect(deadLetter.state == .deadLetter)
        #expect(deadLetter.lastError == "stale")
        #expect(refetchedFamilyId == operation.familyId)
    }

    @Test("concurrent drains serialize one atomic claim")
    @MainActor
    func concurrentDrainsSerializeClaim() async throws {
        let store = try makeStore()
        let api = RecordingMutationAPI()
        api.delayNanoseconds = 50_000_000
        let repo = TodoRepository(mutationStore: store, serverMutationAPI: api)
        let operation = try appendStatusMutation(
            to: store,
            familyId: "family-drain",
            todoId: "todo-drain"
        )

        async let first: Void = repo.drainMutations(familyId: operation.familyId)
        async let second: Void = repo.drainMutations(familyId: operation.familyId)
        _ = await (first, second)

        #expect(api.appliedOperations.map(\.id) == [operation.id])
        #expect(try store.operation(id: operation.id)?.state == .acknowledged)
    }

    @Test("pending summary reports durable queued work")
    @MainActor
    func pendingSummaryReportsQueuedWork() throws {
        let store = try makeStore()
        _ = try appendStatusMutation(to: store, familyId: "family-summary", todoId: "todo-summary")
        let summary = try store.pendingSummary(familyId: "family-summary")
        #expect(summary.count == 1)
        #expect(summary.earliestSequence == 1)
    }

    @MainActor
    private func makeStore() throws -> SQLiteTodoMutationStoreRepository {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mutation-contract-\(UUID().uuidString)", isDirectory: true)
        return try SQLiteTodoMutationStoreRepository(applicationSupportDirectory: directory)
    }

    @MainActor
    private func appendStatusMutation(
        to store: SQLiteTodoMutationStoreRepository,
        familyId: String,
        todoId: String
    ) throws -> TodoMutationOperation {
        let expectedUpdatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        return try store.appendAtomically(
            familyId: familyId,
            todoId: todoId,
            payload: .statusTransition(
                TodoStatusTransitionPayload(
                    from: .pending,
                    to: .done,
                    actorMemberId: "member-1",
                    expectedUpdatedAt: expectedUpdatedAt
                )
            ),
            expectedUpdatedAt: expectedUpdatedAt
        )
    }
}
private actor RetrySleeperProbe {
    private(set) var calls = 0
    private(set) var requestedNanoseconds: UInt64?
    private var callWaiters: [CheckedContinuation<Void, Never>] = []
    private var sleepWaiters: [CheckedContinuation<Void, Never>] = []

    func sleep(nanoseconds: UInt64) async {
        calls += 1
        requestedNanoseconds = nanoseconds
        let pending = callWaiters
        callWaiters.removeAll()
        pending.forEach { $0.resume() }
        await withCheckedContinuation { continuation in
            sleepWaiters.append(continuation)
        }
    }

    func waitForCall() async {
        if calls > 0 { return }
        await withCheckedContinuation { continuation in
            callWaiters.append(continuation)
        }
    }

    func release() {
        let pending = sleepWaiters
        sleepWaiters.removeAll()
        pending.forEach { $0.resume() }
    }
}

@MainActor
private final class RecordingMutationAPI: TodoServerMutationAPI, @unchecked Sendable {
    private(set) var appliedOperations: [TodoMutationOperation] = []
    var result = TodoMutationResult(
        updatedAt: Date(timeIntervalSince1970: 1_700_000_010),
        activityId: nil,
        acknowledgedAt: Date(timeIntervalSince1970: 1_700_000_011)
    )
    var error: Error?
    var delayNanoseconds: UInt64 = 0

    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        appliedOperations.append(operation)
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        if let error { throw error }
        return result
    }
}

private enum TransportFailure: Error, CustomStringConvertible {
    case offline

    var description: String { "offline" }
}
