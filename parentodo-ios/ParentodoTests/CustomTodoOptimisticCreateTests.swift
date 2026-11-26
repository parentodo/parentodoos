import Foundation
import Testing
@testable import Parentodo

/// A custom Todo write is queued into Firestore's cache and drained behind the create sheet, so the
/// row has to exist as a projection before the server writes its document.
@Suite("Custom Todo optimistic create")
struct CustomTodoOptimisticCreateTests {
    private let familyId = "family-1"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("a queued create projects its row before the server writes it")
    @MainActor func queuedCreateProjectsRow() {
        let store = makeStore()
        let operation = makeOperation()

        let merged = store.mergedTodos(authoritativeTodos: [], operations: [operation])

        #expect(merged.map(\.id) == [expectedTodoId(for: operation)])
        #expect(merged.first?.title == "Buy milk")
        #expect(merged.first?.status == .pending)
        #expect(merged.first?.windowStart == "2026-11-07")
        #expect(merged.first?.sortOrder == CustomTodoDocumentBuilder.sortOrder)
    }

    @Test("the authoritative document replaces the projection instead of duplicating it")
    @MainActor func authoritativeDocumentReplacesProjection() throws {
        let store = makeStore()
        let operation = makeOperation()
        let todoId = expectedTodoId(for: operation)
        let authoritative = Todo(
            id: todoId,
            title: "Buy milk",
            sortOrder: 1,
            windowStart: "2026-11-07",
            windowEnd: "2026-11-07",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            updatedAt: now,
            completedAt: nil,
            taskType: nil,
            createdAt: now
        )

        let merged = store.mergedTodos(authoritativeTodos: [authoritative], operations: [operation])

        #expect(merged.count == 1)
        #expect(try #require(merged.first).updatedAt == now)
    }

    @Test("a rejected create drops the projected row")
    @MainActor func rejectedCreateDropsProjection() {
        let store = makeStore()
        let rejected = TodoMutationOperation(
            id: makeOperation().id,
            familyId: familyId,
            actorUID: "user-1",
            payload: .customTodoCreate(customTodoCreatePayload()),
            state: .rejected,
            lastErrorCode: .server
        )

        #expect(store.mergedTodos(authoritativeTodos: [], operations: [rejected]).isEmpty)
        #expect(store.pendingCustomTodoCreateTodoIds.isEmpty)
    }

    @Test("an uncommitted custom row blocks lifecycle mutations until it is saved")
    @MainActor func pendingCustomTodoBlocksLifecycleMutations() {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let operation = makeOperation()
        let todoId = expectedTodoId(for: operation)
        store.mutationOperations = [operation]
        store.todos = store.mergedTodos(authoritativeTodos: [], operations: [operation])

        #expect(store.pendingCustomTodoCreateTodoIds == [todoId])
        store.softDeleteTodo(todoId)

        #expect(store.lastError == FamilyDataStore.customTodoStillSavingMessage)
        #expect(store.todos.map(\.id) == [todoId])
        #expect(store.todos.first?.status == .pending)
        #expect(repo.softDeleteCalled == false)
    }

    @Test("an acknowledged create stops blocking lifecycle mutations once the document lands")
    @MainActor func committedCustomTodoAcceptsLifecycleMutations() {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let operation = TodoMutationOperation(
            id: makeOperation().id,
            familyId: familyId,
            actorUID: "user-1",
            payload: .customTodoCreate(customTodoCreatePayload()),
            state: .acknowledged
        )
        let todoId = expectedTodoId(for: operation)
        let authoritative = Todo(
            id: todoId,
            title: "Buy milk",
            sortOrder: 1,
            windowStart: "2026-11-07",
            windowEnd: "2026-11-07",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            updatedAt: now,
            completedAt: nil,
            taskType: nil,
            createdAt: now
        )
        store.mutationOperations = [operation]
        #expect(store.pendingCustomTodoCreateTodoIds == [todoId])

        store.authoritativeTodos = [authoritative]
        store.todos = store.mergedTodos(authoritativeTodos: [authoritative], operations: [operation])

        #expect(store.pendingCustomTodoCreateTodoIds.isEmpty)

        store.archiveTodo(todoId)

        #expect(store.lastError == nil)
        #expect(store.todos.first?.status == .archived)
    }

    @Test("create returns without calling the server")
    @MainActor func createQueuesWithoutCallingTheServer() async throws {
        let server = RecordingServerMutationAPI()
        let repo = TodoRepository(serverMutationAPI: server)
        repo.operationActorUIDProvider = { "user-1" }
        let enqueued = OperationBox()
        repo.syncStorage = FakeTodoSyncStorage()
        repo.syncStorageProbe.onWriteOperation = { enqueued.operations.append($0) }

        try await repo.createCustomTodos(
            familyId: familyId,
            request: TodoCustomTodoRequest(
                title: "Buy milk",
                memberIds: [],
                subjectKind: .family,
                guideId: nil,
                windowStart: "2026-11-07",
                windowEnd: "2026-11-07",
                precision: .day,
                dueAt: nil,
                actorMemberId: "parent-1"
            )
        )

        let operation = try #require(enqueued.operations.first)
        #expect(enqueued.operations.count == 1)
        #expect(operation.type == .customTodoCreate)
        #expect(operation.state == .queued)
        #expect(operation.familyId == familyId)
        #expect(server.appliedOperationIds.isEmpty)
    }

    @MainActor
    private func makeStore(repo: MockTodoRepository = MockTodoRepository()) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = familyId
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            )
        ]
        return store
    }

    private func makeOperation(operationId: String = "operation-optimistic-1") -> TodoMutationOperation {
        TodoMutationOperation(
            id: operationId,
            familyId: familyId,
            actorUID: "user-1",
            payload: .customTodoCreate(customTodoCreatePayload())
        )
    }

    private func customTodoCreatePayload() -> TodoCustomTodoCreatePayload {
        TodoCustomTodoCreatePayload(
            title: "Buy milk",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-11-07",
            windowEnd: "2026-11-07",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-1"
        )
    }

    private func expectedTodoId(for operation: TodoMutationOperation) -> String {
        CustomTodoDocumentBuilder.todoId(operationId: operation.id, subjectMemberId: nil)
    }
}

private final class OperationBox: @unchecked Sendable {
    var operations: [TodoMutationOperation] = []
}

private final class RecordingServerMutationAPI: TodoServerMutationAPI, @unchecked Sendable {
    var appliedOperationIds: [String] = []

    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        appliedOperationIds.append(operation.id)
        return TodoMutationResult(updatedAt: Date(), activityId: nil, acknowledgedAt: Date())
    }
}
