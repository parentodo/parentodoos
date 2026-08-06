import Foundation
import Testing
@testable import Parentodo

@Suite("TodoRepository Chain Shift Transactions", .serialized, .tags(.integration))
struct TodoRepositoryChainShiftTransactionTests {
    init() async {
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }
    @Test("chain shift routes canonical scope and revisions to the lifecycle boundary")
    @MainActor
    func chainShiftRoutesCanonicalPayload() async throws {
        let api = RecordingChainLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        repo.operationActorUIDProvider = { "test-uid" }
        repo.operationEnqueueOverride = { _ in }
        repo.operationAcknowledgementOverride = { _ in }
        let revision = Date(timeIntervalSince1970: 1_700_000_000)
        let offset = DateComponents(day: 2)

        let committed = try await repo.shiftTodosWithChainCommitted(
            familyId: "family-1",
            payload: TodoScheduleShiftPayload(
                targetTodoId: "todo-2",
                offset: offset,
                affectedTodoIds: ["todo-3", "todo-1", "todo-2", "todo-1"],
                actorMemberId: "parent-1",
                expectedUpdatedAtByTodoId: ["todo-1": revision, "todo-2": revision, "todo-3": revision]
            )
        )

        #expect(committed.map(\.id) == ["todo-1", "todo-2", "todo-3"])

        let request = try #require(api.requests.first)
        #expect(request.familyId == "family-1")
        #expect(request.targetTodoId == "todo-2")
        #expect(request.affectedTodoIds == ["todo-1", "todo-2", "todo-3"])
        #expect(request.offset == offset)
        #expect(request.revisions == ["todo-1": revision, "todo-2": revision, "todo-3": revision])
    }

    @Test("chain shift propagates server errors without pre-boundary Firestore mutation")
    @MainActor
    func chainShiftPropagatesServerError() async throws {
        let api = RecordingChainLifecycleAPI()
        api.error = TodoLifecycleAPIError.stale
        let repo = TodoRepository(lifecycleAPI: api)
        repo.operationActorUIDProvider = { "test-uid" }
        repo.operationEnqueueOverride = { _ in }
        repo.operationAcknowledgementOverride = { _ in }

        await #expect(throws: TodoLifecycleAPIError.stale) {
            _ = try await repo.shiftTodosWithChainCommitted(
                familyId: "family-2",
                payload: TodoScheduleShiftPayload(
                    targetTodoId: "todo-1",
                    offset: DateComponents(day: 1),
                    affectedTodoIds: ["todo-1", "todo-2"],
                    actorMemberId: "parent-1",
                    expectedUpdatedAtByTodoId: [
                        "todo-1": Date(timeIntervalSince1970: 1_700_000_000),
                        "todo-2": Date(timeIntervalSince1970: 1_700_000_000)
                    ]
                )
            )
        }
        #expect(api.requests.count == 1)
    }
}

@MainActor
private final class RecordingChainLifecycleAPI: TodoLifecycleAPIClient, @unchecked Sendable {
    struct Request: Equatable {
        let familyId: String
        let targetTodoId: String
        let affectedTodoIds: [String]
        let offset: DateComponents
        let revisions: [String: Date]
    }
    var requests: [Request] = []
    var error: Error?

    func shiftChain(familyId: String, targetTodoId: String, affectedTodoIds: [String], offset: DateComponents, expectedUpdatedAtByTodoId: [String: Date]) async throws {
        requests.append(.init(familyId: familyId, targetTodoId: targetTodoId, affectedTodoIds: affectedTodoIds, offset: offset, revisions: expectedUpdatedAtByTodoId))
        if let error { throw error }
    }
    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt] {
        requests.append(.init(familyId: familyId, targetTodoId: targetTodoId, affectedTodoIds: affectedTodoIds, offset: offset, revisions: expectedUpdatedAtByTodoId))
        if let error { throw error }

        let acknowledgedAt = Date(timeIntervalSince1970: 1_700_000_001)
        let todos = try affectedTodoIds.map { todoId -> Todo in
            guard let updatedAt = expectedUpdatedAtByTodoId[todoId] else {
                throw TodoLifecycleAPIError.schema("Missing mock revision")
            }
            return Todo(
                id: todoId,
                title: "Committed \(todoId)",
                sortOrder: 0,
                windowStart: "2026-01-01",
                windowEnd: "2026-01-01",
                precision: .day,
                dueAt: nil,
                memo: nil,
                status: .pending,
                updatedAt: updatedAt,
                completedAt: nil,
                taskType: nil,
                createdAt: nil
            )
        }
        return [
            TodoLifecycleMutationReceipt(
                updatedAt: acknowledgedAt,
                acknowledgedAt: acknowledgedAt,
                todos: todos
            )
        ]
    }
    func upgradeGuide(guideId: String, subjectMemberId: String, toVersion: Int, expectedSubscriptionUpdatedAt: Date?) async throws {}
    func unsubscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws {}
    func createCustomTodos(familyId: String, request: TodoCustomTodoRequest) async throws -> [Todo] {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }
    func transitionTodoStatus(familyId: String, todoId: String, targetStatus: TodoStatus, expectedUpdatedAt: Date, occurredOn: String?) async throws -> TodoMutationResult { throw TodoLifecycleAPIError.invalidRequest("unused") }
    func archiveTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw TodoLifecycleAPIError.invalidRequest("unused") }
    func restoreTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw TodoLifecycleAPIError.invalidRequest("unused") }
    func hardDeleteExpiredTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw TodoLifecycleAPIError.invalidRequest("unused") }
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        guard case .scheduleShift(let payload) = operation.payload else {
            throw TodoLifecycleAPIError.invalidRequest("unused")
        }
        let receipts = try await shiftChainCommitted(
            familyId: operation.familyId,
            targetTodoId: payload.targetTodoId,
            affectedTodoIds: payload.affectedTodoIds,
            offset: payload.offset,
            expectedUpdatedAtByTodoId: payload.expectedUpdatedAtByTodoId
        )
        let receipt = try #require(receipts.first)
        return TodoMutationResult(
            updatedAt: receipt.updatedAt,
            activityId: nil,
            acknowledgedAt: receipt.acknowledgedAt,
            todos: receipt.todos
        )
    }
}
