import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Custom Todo two-child emulator flow", .serialized, .tags(.integration))
struct CustomTodoTwoChildEmulatorTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw TwoChildEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("one two-child form save stores two Todos that replay and complete independently")
    @MainActor
    func twoChildSaveReplaysAndCompletesIndependently() async throws {
        let context = try await makeContext()
        defer {
            context.store.resetSession()
            context.identity.signOut()
        }
        try #require(context.childIds.count == 2)
        #expect(Set(context.store.childMembers.map(\.id)) == Set(context.childIds))

        let operation = try await saveTwoChildCustomTodo(context)
        let payload = try #require(operation.customTodoCreatePayload)
        try assertEncodedRequest(payload)
        let expectedIds = expectedTodoIds(operationId: operation.id, childIds: context.childIds)
        let acknowledgement = try await verifyFirstWrite(
            context: context,
            operation: operation,
            payload: payload,
            expectedIds: expectedIds
        )
        try await verifyReplay(
            context: context,
            operation: operation,
            acknowledgement: acknowledgement,
            payload: payload,
            expectedIds: expectedIds
        )
        try await verifyIndependentCompletion(
            context: context,
            operationId: operation.id,
            payload: payload,
            expectedIds: expectedIds
        )
    }

    @MainActor
    private func makeContext() async throws -> TwoChildContext {
        let identity = try await AuthenticatedFamilyFixture.make(
            prefix: "custom-two-child",
            createFamily: false
        )
        let family = try await FamilyRepository().createFamily(
            userId: identity.uid,
            memberName: "Parent",
            gender: "unspecified",
            birthDate: nil,
            children: [
                ChildInput(
                    name: "First child",
                    gender: "unspecified",
                    birthDate: Date(timeIntervalSince1970: 1_704_067_200),
                    isBorn: true
                ),
                ChildInput(
                    name: "Second child",
                    gender: "unspecified",
                    birthDate: Date(timeIntervalSince1970: 1_735_689_600),
                    isBorn: true
                )
            ]
        )
        let api = TodoLifecycleAPIClientRepository()
        let repository = TodoRepository(lifecycleAPI: api, serverMutationAPI: api)
        let store = FamilyDataStore(
            todoRepo: repository,
            familyRepo: FamilyRepository(),
            userRepo: UserRepository()
        )
        try await store.prepareFamilyContext(familyId: family.familyId, uid: identity.uid)
        return TwoChildContext(
            identity: identity,
            familyId: family.familyId,
            childIds: family.childMemberIds,
            familyRef: UserRepository.firestoreDB.collection("family").document(family.familyId),
            repository: repository,
            store: store
        )
    }

    @MainActor
    private func saveTwoChildCustomTodo(_ context: TwoChildContext) async throws -> TodoMutationOperation {
        let viewModel = NewEditViewModel(store: context.store)
        viewModel.title = "Two children duty"
        for childId in context.childIds {
            viewModel.toggleMemberSubject(childId)
        }
        viewModel.selectChip(.today)
        #expect(viewModel.selectedChildIds == Set(context.childIds))
        #expect(await viewModel.validateAndSave() == .success)
        return try await waitForCustomTodoOperation(
            repository: context.repository,
            familyId: context.familyId,
            uid: context.identity.uid
        )
    }

    private func assertEncodedRequest(_ payload: TodoCustomTodoCreatePayload) throws {
        #expect(payload.subjectKind == .member)
        #expect(payload.guideId == nil)
        #expect(payload.selection?.kind == .today)
        #expect(payload.today.map(CivilDatePolicy.isCanonical) == true)
        #expect(payload.firstWeekday.map { (1...7).contains($0) } == true)
    }

    @MainActor
    private func verifyFirstWrite(
        context: TwoChildContext,
        operation: TodoMutationOperation,
        payload: TodoCustomTodoCreatePayload,
        expectedIds: Set<String>
    ) async throws -> [String: Any] {
        #expect(payload.memberIds.sorted() == context.childIds.sorted())
        try await waitUntil("the two server Todos reach the store") {
            let committed = Set(context.store.authoritativeTodos.filter { $0.updatedAt != nil }.map(\.id))
            return expectedIds.isSubset(of: committed)
        }
        let acknowledgement = try await waitForAcknowledgement(
            familyRef: context.familyRef,
            operationId: operation.id,
            timeout: .seconds(60)
        )
        #expect(acknowledgement["state"] as? String == TodoMutationState.acknowledged.rawValue)
        let encodedPayload = try #require(acknowledgement["payload"] as? [String: Any])
        let encodedSelection = encodedPayload["selection"] as? [String: Any]
        #expect(encodedSelection?["kind"] as? String == payload.selection?.kind.rawValue)
        #expect(encodedPayload["today"] as? String == payload.today)
        #expect(encodedPayload["first_weekday"] as? Int == payload.firstWeekday)

        let written = try await serverTodos(familyRef: context.familyRef)
        try assertTwoChildTodos(
            written,
            operationId: operation.id,
            payload: payload,
            childIds: context.childIds
        )
        #expect(Set(context.store.authoritativeTodos.map(\.id)) == expectedIds)
        return acknowledgement
    }

    @MainActor
    private func verifyReplay(
        context: TwoChildContext,
        operation: TodoMutationOperation,
        acknowledgement: [String: Any],
        payload: TodoCustomTodoCreatePayload,
        expectedIds: Set<String>
    ) async throws {
        try await waitUntil("the first drain settles") {
            !context.repository.operationDrainFamilies.contains(context.familyId)
        }
        let decoded = try #require(
            TodoRepository.operationFromDocument(
                id: operation.id,
                familyId: context.familyId,
                data: acknowledgement
            )
        )
        let replay = decoded.withServerState(
            state: .queued,
            attemptCount: 0,
            lastErrorCode: nil,
            updatedAt: Date()
        )
        try context.repository.enqueue(replay)
        try await waitUntil("the replayed operation reaches the server as queued") {
            let data = try await context.familyRef.collection("operations").document(operation.id)
                .getDocument(source: .server).data()
            return data?["state"] as? String == TodoMutationState.queued.rawValue
        }
        await context.repository.drainOperations(familyId: context.familyId)
        _ = try await waitForAcknowledgement(
            familyRef: context.familyRef,
            operationId: operation.id,
            timeout: .seconds(60)
        )

        let replayed = try await serverTodos(familyRef: context.familyRef)
        #expect(replayed.count == 2)
        #expect(Set(replayed.keys) == expectedIds)
        try assertTwoChildTodos(
            replayed,
            operationId: operation.id,
            payload: payload,
            childIds: context.childIds
        )
        try await waitUntil("the Store keeps the same two authoritative IDs after replay") {
            Set(context.store.authoritativeTodos.map(\.id)) == expectedIds
        }
    }

    @MainActor
    private func verifyIndependentCompletion(
        context: TwoChildContext,
        operationId: String,
        payload: TodoCustomTodoCreatePayload,
        expectedIds: Set<String>
    ) async throws {
        let firstId = try #require(context.childIds.first.map {
            CustomTodoDocumentBuilder.todoId(operationId: operationId, subjectMemberId: $0)
        })
        let secondId = try #require(context.childIds.last.map {
            CustomTodoDocumentBuilder.todoId(operationId: operationId, subjectMemberId: $0)
        })
        let before = try await serverTodos(familyRef: context.familyRef)
        #expect(Set(before.keys) == expectedIds)
        #expect(before[secondId]?["status"] as? String == TodoStatus.pending.rawValue)
        let secondOccurrenceBefore = occurrenceState(before[secondId])

        let occurredOn = try #require(payload.today)
        let completion = try #require(context.store.toggleTodo(firstId, occurredOn: occurredOn))
        await completion.value
        try await waitUntil("the completed Todo reaches done on the server") {
            let data = try await context.familyRef.collection("todos").document(firstId)
                .getDocument(source: .server).data()
            return data?["status"] as? String == TodoStatus.done.rawValue
        }

        let firstAfter = try await requireServerTodo(firstId, context: context, operationId: operationId)
        let secondAfter = try await requireServerTodo(secondId, context: context, operationId: operationId)
        #expect(firstAfter["status"] as? String == TodoStatus.done.rawValue)
        #expect(firstAfter["occurred_on"] as? String == occurredOn)
        #expect(secondAfter["status"] as? String == TodoStatus.pending.rawValue)
        #expect(occurrenceState(secondAfter) == secondOccurrenceBefore)
        #expect(secondOccurrenceBefore != occurredOn)
        #expect(secondAfter["completed_at"] is NSNull)
        #expect(secondAfter["completed_by"] is NSNull)
    }

    @MainActor
    private func assertTwoChildTodos(
        _ todos: [String: [String: Any]],
        operationId: String,
        payload: TodoCustomTodoCreatePayload,
        childIds: [String]
    ) throws {
        #expect(todos.count == 2)
        let idsByChild = Dictionary(uniqueKeysWithValues: childIds.map { childId in
            (childId, CustomTodoDocumentBuilder.todoId(operationId: operationId, subjectMemberId: childId))
        })
        #expect(Set(todos.keys) == Set(idsByChild.values))
        for (childId, todoId) in idsByChild {
            let data = try #require(todos[todoId], "missing server Todo for child \(childId)")
            #expect(data["title"] as? String == payload.title)
            #expect(data["subject_kind"] as? String == SubjectKind.member.rawValue)
            #expect(data["subject_member_id"] as? String == childId)
            #expect(data["window_start"] as? String == payload.windowStart)
            #expect(data["window_end"] as? String == payload.windowEnd)
            #expect(data["precision"] as? String == payload.precision.rawValue)
            #expect(data["status"] as? String == TodoStatus.pending.rawValue)
            #expect(data["guide_id"] is NSNull)
            #expect(data["source_guide_id"] is NSNull)
            #expect(data["source_guide_item_id"] is NSNull)
            #expect(data["subscription_id"] is NSNull)
            #expect(data["guide_version"] is NSNull)
            #expect(data["anchor_ref"] is NSNull)
            #expect(data["schedule_rule"] is NSNull)
        }
    }

    /// Reads one Todo from the server; when it is missing, the failure names every server
    /// Todo, every operation and the Store's IDs, so a one-off failure can be diagnosed from the log.
    @MainActor
    private func requireServerTodo(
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

    private func occurrenceState(_ data: [String: Any]?) -> String {
        guard let value = data?["occurred_on"] else { return "absent" }
        return value is NSNull ? "null" : String(describing: value)
    }

    private func expectedTodoIds(operationId: String, childIds: [String]) -> Set<String> {
        Set(childIds.map { childId in
            CustomTodoDocumentBuilder.todoId(operationId: operationId, subjectMemberId: childId)
        })
    }

    @MainActor
    private func serverTodos(familyRef: DocumentReference) async throws -> [String: [String: Any]] {
        let snapshot = try await familyRef.collection("todos").getDocuments(source: .server)
        return Dictionary(uniqueKeysWithValues: snapshot.documents.map { ($0.documentID, $0.data()) })
    }

    @MainActor
    private func waitForCustomTodoOperation(
        repository: TodoRepository,
        familyId: String,
        uid: String
    ) async throws -> TodoMutationOperation {
        var found: TodoMutationOperation?
        try await waitUntil("the custom Todo operation is enqueued") {
            found = try await repository.loadOperations(familyId: familyId).first {
                $0.type == .customTodoCreate && $0.actorUID == uid
            }
            return found != nil
        }
        return try #require(found)
    }

    @MainActor
    private func waitForAcknowledgement(
        familyRef: DocumentReference,
        operationId: String,
        timeout: Duration = .seconds(30)
    ) async throws -> [String: Any] {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        var lastState = "unread"
        var lastError = "none"
        while ContinuousClock.now < deadline {
            let data = try await familyRef.collection("operations").document(operationId)
                .getDocument(source: .server).data()
            lastState = data?["state"] as? String ?? "missing"
            lastError = data?["last_error_code"] as? String ?? "none"
            if let data, lastState == TodoMutationState.acknowledged.rawValue {
                return data
            }
            if lastState == TodoMutationState.rejected.rawValue {
                throw TwoChildWaitTimeout(
                    description: "the custom Todo operation is acknowledged (rejected with \(lastError))"
                )
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw TwoChildWaitTimeout(
            description: "the custom Todo operation is acknowledged (last state \(lastState), error \(lastError))"
        )
    }

    @MainActor
    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(30),
        _ condition: @MainActor () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw TwoChildWaitTimeout(description: description)
    }
}

@MainActor
private struct TwoChildContext {
    let identity: AuthenticatedFamilyFixture
    let familyId: String
    let childIds: [String]
    let familyRef: DocumentReference
    let repository: TodoRepository
    let store: FamilyDataStore
}

private struct TwoChildWaitTimeout: Error, CustomStringConvertible {
    let description: String
}

private struct TwoChildMissingServerTodo: Error, CustomStringConvertible {
    let description: String
}

private struct TwoChildEmulatorSkip: Error, CustomStringConvertible {
    var description: String { "Firebase emulator is not reachable; two-child integration test skipped." }
}
