import Foundation
import Testing
@testable import Parentodo

/// Contract: a retryable replay failure still leaves the persisted intent in the
/// queue, so the error handed to the caller must promise that retry. Reporting a
/// plain failure would contradict the drain that applies the change later.
@Suite("Todo mutation queue failure contract")
struct TodoMutationQueueFailureContractTests {
    @Test("a network failure keeps the operation queued and tells the caller it will retry")
    @MainActor func networkFailureKeepsTheOperationQueuedAndSaysItWillRetry() async throws {
        let api = SwitchableServerMutationAPI(error: .network("offline"))
        let repo = TodoRepository(serverMutationAPI: api)
        repo.operationActorUIDProvider = { "user-1" }
        repo.syncStorage = FakeTodoSyncStorage()
        var enqueued: [TodoMutationOperation] = []
        var acknowledged: [String] = []
        repo.syncStorageProbe.onWriteOperation = { enqueued.append($0) }
        repo.syncStorageProbe.onAcknowledgement = { acknowledged.append($0) }
        let operation = makeOperation()

        do {
            _ = try await repo.enqueueAndReplay(operation)
            Issue.record("Expected the network failure to surface to the caller")
        } catch let error as TodoMutationQueuedForRetry {
            let message = error.localizedDescription
            #expect(message == AppStrings.common(
                "app.error.queued_retry",
                defaultValue: "This change could not be applied yet. It is saved and will retry automatically."
            ))
            #expect(message.localizedCaseInsensitiveContains("saved"))
            #expect(message.localizedCaseInsensitiveContains("retry"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }

        #expect(enqueued.map(\.id) == [operation.id])
        #expect(enqueued.first?.state == .queued)
        #expect(api.applyCount == 1)
        #expect(acknowledged.isEmpty)

        api.error = nil
        _ = try await repo.replay(try #require(enqueued.first))
        #expect(api.applyCount == 2)
        #expect(acknowledged == [operation.id])
    }

    @Test("a terminal failure propagates unchanged and never promises a retry")
    @MainActor func terminalFailurePropagatesUnchangedWithoutARetryPromise() async throws {
        let api = SwitchableServerMutationAPI(error: .stale)
        let repo = TodoRepository(serverMutationAPI: api)
        repo.operationActorUIDProvider = { "user-1" }
        repo.syncStorage = FakeTodoSyncStorage()
        repo.syncStorageProbe.onWriteOperation = { _ in }
        repo.syncStorageProbe.onAcknowledgement = { _ in }

        do {
            _ = try await repo.enqueueAndReplay(makeOperation())
            Issue.record("Expected the stale failure to surface to the caller")
        } catch let error as TodoLifecycleAPIError {
            #expect(error == .stale)
            #expect(!error.localizedDescription.localizedCaseInsensitiveContains("retry"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(api.applyCount == 1)
    }

    @MainActor
    private func makeOperation() -> TodoMutationOperation {
        TodoMutationOperation(
            familyId: "family-1",
            actorUID: "user-1",
            payload: .guideUnsubscribe(
                TodoGuideUnsubscribePayload(
                    subscriptionId: "guide-1__member-1",
                    subjectMemberId: "member-1",
                    guideId: "guide-1",
                    guideVersion: 1,
                    actorMemberId: "parent-1"
                )
            )
        )
    }
}

@MainActor
private final class SwitchableServerMutationAPI: TodoServerMutationAPI, @unchecked Sendable {
    var error: TodoLifecycleAPIError?
    var applyCount = 0

    init(error: TodoLifecycleAPIError?) {
        self.error = error
    }

    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        applyCount += 1
        if let error { throw error }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return TodoMutationResult(updatedAt: now, activityId: nil, acknowledgedAt: now)
    }
}
