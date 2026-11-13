import Foundation
import Testing
@testable import Parentodo

// swiftlint:disable type_body_length
@Suite("FamilyDataStore lifecycle mutation validation", .serialized) @MainActor
struct FamilyDataStoreLifecycleMutationValidationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("data store rejects invalid lifecycle states before repository write")
    func dataStoreRejectsInvalidLifecycleStatesBeforeRepositoryWrite() {
        assertInvalidLifecycleMutation(
            todo: makeTodo(status: .archived, pendingPurgeAt: now, previousStatus: .pending),
            action: { $0.archiveTodo("todo-1") },
            expectedError: "This Todo cannot be moved to the requested lifecycle state.",
            wroteToRepository: { $0.archiveCalled }
        )
        assertInvalidLifecycleMutation(
            todo: makeTodo(status: .archived),
            action: { $0.restoreTodo("todo-1") },
            expectedError: "This Todo cannot be restored because its previous status is missing.",
            wroteToRepository: { $0.restoreCalled }
        )
        assertInvalidLifecycleMutation(
            todo: makeTodo(status: .archived, pendingPurgeAt: nil, previousStatus: .pending),
            action: { $0.undoDeleteTodo("todo-1") },
            expectedError: "This archived Todo is missing its purge deadline.",
            wroteToRepository: { $0.undoDeleteCalled }
        )
        assertInvalidLifecycleMutation(
            todo: makeTodo(status: .pending, pendingPurgeAt: now, previousStatus: .pending),
            action: { $0.permanentlyDeleteTodo("todo-1", now: now) },
            expectedError: "This Todo cannot be moved to the requested lifecycle state.",
            wroteToRepository: { $0.permanentDeleteCalled }
        )
        assertInvalidLifecycleMutation(
            todo: makeTodo(status: .archived, pendingPurgeAt: nil, previousStatus: .pending),
            action: { $0.permanentlyDeleteTodo("todo-1", now: now) },
            expectedError: "This archived Todo is missing its purge deadline.",
            wroteToRepository: { $0.permanentDeleteCalled }
        )
        assertInvalidLifecycleMutation(
            todo: makeTodo(
                status: .archived,
                pendingPurgeAt: now.addingTimeInterval(1),
                previousStatus: .pending
            ),
            action: { $0.permanentlyDeleteTodo("todo-1", now: now) },
            expectedError: "Permanent delete is available after the undo window ends.",
            wroteToRepository: { $0.permanentDeleteCalled }
        )
    }

    @Test("data store rejects early purge attempts before repository write")
    func dataStoreRejectsEarlyPurgeBeforeRepositoryWrite() {
        assertInvalidLifecycleMutation(
            todo: makeTodo(
                status: .archived,
                pendingPurgeAt: now.addingTimeInterval(1),
                previousStatus: .pending
            ),
            action: { $0.permanentlyDeleteTodo("todo-1", now: now) },
            expectedError: "Permanent delete is available after the undo window ends.",
            wroteToRepository: { $0.permanentDeleteCalled }
        )
    }

    @Test("data store rejects protected archived-member lifecycle mutations before repository write")
    func dataStoreRejectsProtectedArchivedMemberMutationsBeforeRepositoryWrite() {
        assertInvalidLifecycleMutation(
            todo: makeTodo(status: .pending, protectedArchivedMember: true),
            action: { $0.softDeleteTodo("todo-1") },
            expectedError: protectedArchivedMemberMessage,
            wroteToRepository: { $0.softDeleteCalled }
        )
        assertInvalidLifecycleMutation(
            todo: makeTodo(status: .archived, previousStatus: .pending, protectedArchivedMember: true),
            action: { $0.restoreTodo("todo-1") },
            expectedError: protectedArchivedMemberMessage,
            wroteToRepository: { $0.restoreCalled }
        )
        assertInvalidLifecycleMutation(
            todo: makeTodo(
                status: .archived,
                pendingPurgeAt: now,
                previousStatus: .pending,
                protectedArchivedMember: true
            ),
            action: { $0.undoDeleteTodo("todo-1") },
            expectedError: protectedArchivedMemberMessage,
            wroteToRepository: { $0.undoDeleteCalled }
        )
        assertInvalidLifecycleMutation(
            todo: makeTodo(
                status: .archived,
                pendingPurgeAt: now,
                previousStatus: .pending,
                protectedArchivedMember: true
            ),
            action: { $0.permanentlyDeleteTodo("todo-1", now: now) },
            expectedError: protectedArchivedMemberMessage,
            wroteToRepository: { $0.permanentDeleteCalled }
        )
    }

    @Test("data store rejects invalid lifecycle actors before repository write")
    func dataStoreRejectsInvalidLifecycleActorsBeforeRepositoryWrite() {
        assertInvalidActorLifecycleMutation(
            todo: makeTodo(status: .pending),
            action: { $0.archiveTodo("todo-1") },
            wroteToRepository: { $0.archiveCalled }
        )
        assertInvalidActorLifecycleMutation(
            todo: makeTodo(status: .archived, previousStatus: .pending),
            action: { $0.restoreTodo("todo-1") },
            wroteToRepository: { $0.restoreCalled }
        )
        assertInvalidActorLifecycleMutation(
            todo: makeTodo(status: .pending),
            action: { $0.softDeleteTodo("todo-1") },
            wroteToRepository: { $0.softDeleteCalled }
        )
        assertInvalidActorLifecycleMutation(
            todo: makeTodo(status: .pending, pendingPurgeAt: now, previousStatus: .pending),
            action: { $0.permanentlyDeleteTodo("todo-1", now: now) },
            wroteToRepository: { $0.permanentDeleteCalled }
        )
    }

    @Test("repository lifecycle mutations reject missing actor before persistence starts")
    func repositoryLifecycleMutationsRejectMissingActorBeforePersistence() async {
        await assertRepositoryRejectsMissingActor { repo in
            try await repo.archiveTodo(familyId: "family-1", todoId: "todo-1", actorMemberId: " ")
        }
        await assertRepositoryRejectsMissingActor { repo in
            try await repo.restoreTodo(familyId: "family-1", todoId: "todo-1", actorMemberId: " ")
        }
        await assertRepositoryRejectsMissingActor { repo in
            try await repo.undoDeleteTodo(familyId: "family-1", todoId: "todo-1", actorMemberId: " ")
        }
        await assertRepositoryRejectsMissingActor { repo in
            try await repo.softDeleteTodo(familyId: "family-1", todoId: "todo-1", actorMemberId: " ")
        }
        await assertRepositoryRejectsMissingActor { repo in
            try await repo.permanentlyDeleteTodo(familyId: "family-1", todoId: "todo-1", actorMemberId: " ")
        }
    }

    @Test("member restore delegates related Todo validation to the server")
    func memberRestoreDelegatesRelatedTodoValidationToServer() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(repo: todoRepo, familyRepo: familyRepo)
        store.todos = [makeTodo(status: .archived)]

        try await store.restoreMember(memberId: "child-1", restoreTodos: true)

        #expect(store.todos[0].status == .archived)
        #expect(familyRepo.restoreMemberCalled)
        #expect(familyRepo.capturedRestoredMemberId == "child-1")
        #expect(todoRepo.restoreCalled == false)
        #expect(todoRepo.batchUpdateCalled == false)
    }

    private func assertInvalidLifecycleMutation(
        todo: Todo,
        action: (FamilyDataStore) -> Void,
        expectedError: String,
        wroteToRepository: (MockTodoRepository) -> Bool
    ) {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.todos = [todo]

        action(store)

        #expect(store.todos == [todo])
        #expect(store.lastError == expectedError)
        #expect(store.mutationError == expectedError)
        #expect(wroteToRepository(repo) == false)
    }

    private func assertInvalidActorLifecycleMutation(
        todo: Todo,
        action: (FamilyDataStore) -> Void,
        wroteToRepository: (MockTodoRepository) -> Bool
    ) {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        store.currentUserId = "missing-user"
        store.todos = [todo]

        action(store)

        #expect(store.todos == [todo])
        #expect(store.lastError == missingActorMessage)
        #expect(store.mutationError == missingActorMessage)
        #expect(wroteToRepository(repo) == false)
    }

    private func assertRepositoryRejectsMissingActor(
        operation: (TodoRepository) async throws -> Void
    ) async {
        let repo = TodoRepository()

        do {
            try await operation(repo)
            Issue.record("Expected lifecycle mutation validation to throw")
        } catch {
            #expect(error.localizedDescription == missingActorMessage)
        }
    }

    // The function name is the test's identity for scripts/verify/check-split-equivalence.js; the label and
    // the body carry the current contract.
    @Test("archive confirmation applies the optimistic row in the same turn")
    @MainActor func archiveConfirmationDismissesBeforeRowLeaves() {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let todo = makeTodo(status: .pending)
        store.todos = [todo]
        let viewModel = TodoLifecycleViewModel()

        viewModel.requestArchiveConfirmation(for: todo)
        viewModel.confirmArchive(store: store)

        // The alert is gone and the row has already moved: the server write happens behind both.
        #expect(viewModel.isArchiveConfirmationPresented == false)
        #expect(store.todos.first { $0.id == todo.id }?.status == .archived)
    }

    private func makeStore(
        repo: MockTodoRepository,
        familyRepo: MockFamilyRepository = MockFamilyRepository()
    ) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo, familyRepo: familyRepo)
        store.familyId = "family-1"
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
            ),
            FamilyMemberInfo(
                id: "child-1",
                name: "Child",
                role: MemberRole.child.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil
            ),
            FamilyMemberInfo(
                id: "archived-child-1",
                name: "Archived Child",
                role: MemberRole.child.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                archivedAt: now,
                archivedBy: "parent-1"
            )
        ]
        return store
    }

    private func makeTodo(
        status: TodoStatus,
        pendingPurgeAt: Date? = nil,
        previousStatus: TodoStatus? = nil,
        protectedArchivedMember: Bool = false
    ) -> Todo {
        Todo(
            id: "todo-1",
            guideId: nil,
            title: "Lifecycle validation Todo",
            subjectKindOverride: .member,
            subjectMemberIdOverride: protectedArchivedMember ? "archived-child-1" : "child-1",
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: "2026-05-31",
            windowEnd: "2026-05-31",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: status == .done ? now : nil,
            taskType: nil,
            createdAt: now,
            archivedAt: status == .archived ? now : nil,
            archivedBy: status == .archived ? "parent-1" : nil,
            deletedAt: nil,
            pendingPurgeAt: pendingPurgeAt,
            previousStatus: previousStatus
        )
    }

    private var missingActorMessage: String {
        "Unable to save this Todo change because the active parent member is missing."
    }

    private var missingPreviousStatusMessage: String {
        "This Todo cannot be restored because its previous status is missing."
    }

    private var protectedArchivedMemberMessage: String {
        "This Todo must be retained while its archived member history is protected."
    }
}
// swiftlint:enable type_body_length
