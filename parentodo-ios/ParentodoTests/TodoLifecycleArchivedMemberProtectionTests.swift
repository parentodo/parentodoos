import Foundation
import Testing
@testable import Parentodo

@Suite("Todo lifecycle archived member protection")
struct TodoLifecycleArchivedMemberProtectionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("archived member protection disables mutable lifecycle actions before repository save")
    @MainActor func archivedMemberProtectionBlocksMutableActionsBeforeSave() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let viewModel = TodoLifecycleViewModel(nowProvider: { now })

        store.todos = [makeTodo(status: .pending, subjectMemberId: "child-1")]
        #expect(!viewModel.canSoftDelete(store.todos[0], store: store))
        viewModel.requestSoftDeleteConfirmation(for: store.todos[0], store: store)
        #expect(!viewModel.isSoftDeleteConfirmationPresented)
        #expect(viewModel.errorMessage == protectedMessage)
        viewModel.confirmSoftDelete(store: store)
        try await waitForRepositoryTask()
        #expect(store.todos[0].status == .pending)
        #expect(!repo.softDeleteCalled)

        store.todos = [makeTodo(status: .archived, subjectMemberId: "child-1", previousStatus: .done)]
        #expect(!viewModel.canPerformSecondaryLifecycleAction(store.todos[0], store: store))
        viewModel.performSecondaryLifecycleAction(store.todos[0], store: store)
        try await waitForRepositoryTask()
        #expect(store.todos[0].status == .archived)
        #expect(viewModel.errorMessage == protectedMessage)
        #expect(!repo.restoreCalled)

        store.todos = [makeTodo(
            status: .archived,
            subjectMemberId: "child-1",
            pendingPurgeAt: now,
            previousStatus: .pending
        )]
        #expect(!viewModel.canUndoDelete(store.todos[0], store: store))
        viewModel.undoDelete(store.todos[0], store: store)
        try await waitForRepositoryTask()
        #expect(store.todos[0].status == .archived)
        #expect(viewModel.errorMessage == protectedMessage)
        #expect(!repo.undoDeleteCalled)
    }

    @Test("archiving a member hides every related todo from the parent surfaces and restore returns them")
    @MainActor func archivedMemberTodosStayConsistentAcrossSurfaces() async throws {
        let todoRepo = MockTodoRepository()
        let familyRepo = MockFamilyRepository()
        let store = makeStore(repo: todoRepo, familyRepo: familyRepo, childArchived: false)
        let today = Date().isoDateString
        store.todos = [
            makeTodo(id: "pending", status: .pending, subjectMemberId: "child-1", windowStart: today, windowEnd: today),
            makeTodo(id: "done", status: .done, subjectMemberId: "child-1", windowStart: today, windowEnd: today),
            makeTodo(id: "skipped", status: .skipped, subjectMemberId: "child-1", windowStart: today, windowEnd: today),
            makeTodo(id: "sibling", status: .pending, subjectMemberId: "child-2", windowStart: today, windowEnd: today)
        ]

        try await store.archiveMember(memberId: "child-1", by: "user-1")

        let childTodos = store.todos.filter { $0.subjectMemberId == "child-1" }
        #expect(childTodos.count == 3)
        #expect(childTodos.allSatisfy { $0.status == .archived })
        #expect(childTodos.allSatisfy { $0.previousStatus != nil })
        #expect(store.todosFor(.today).map(\.id) == ["sibling"])
        #expect(store.totalCount == 1)
        #expect(store.completedCount == 0)
        #expect(store.memberStats(for: .all).map(\.name) == ["Sibling"])

        let viewModel = TodoLifecycleViewModel(nowProvider: { now })
        for todo in childTodos {
            #expect(!viewModel.canRestore(todo, store: store))
            #expect(!viewModel.canUndoDelete(todo, store: store))
            #expect(viewModel.permanentDeleteState(for: todo, store: store) == .unavailable(protectedMessage))
        }
        let childIDs = Set(childTodos.map(\.id))
        for id in childIDs {
            #expect(store.permanentlyDeleteTodo(id, now: now) == nil)
        }
        #expect(!todoRepo.permanentDeleteCalled)
        #expect(Set(store.todos.map(\.id)).isSuperset(of: childIDs))

        try await store.restoreMember(memberId: "child-1", restoreTodos: true)

        #expect(familyRepo.capturedRestoreTodos == true)
        #expect(store.todos.first { $0.id == "pending" }?.status == .pending)
        #expect(store.todos.first { $0.id == "done" }?.status == .done)
        #expect(store.todos.first { $0.id == "skipped" }?.status == .skipped)
        #expect(store.todosFor(.today).map(\.id) == ["pending", "sibling"])
        #expect(store.totalCount == 4)
        #expect(store.completedCount == 1)
        #expect(store.memberStats(for: .all).map(\.name) == ["Child", "Sibling"])
        #expect(!viewModel.isArchivedMemberProtected(store.todos.first { $0.id == "pending" }!, store: store))
    }

    @MainActor
    private func makeStore(
        repo: MockTodoRepository,
        familyRepo: MockFamilyRepository? = nil,
        childArchived: Bool = true
    ) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo, familyRepo: familyRepo ?? MockFamilyRepository())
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
                gender: "Girl",
                isBorn: true,
                birthDate: nil,
                archivedAt: childArchived ? now : nil,
                archivedBy: childArchived ? "parent-1" : nil
            ),
            FamilyMemberInfo(
                id: "child-2",
                name: "Sibling",
                role: MemberRole.child.rawValue,
                gender: "Boy",
                isBorn: true,
                birthDate: nil
            )
        ]
        return store
    }

    private func makeTodo(
        id: String = "todo-1",
        status: TodoStatus,
        subjectMemberId: String,
        windowStart: String = "2026-05-31",
        windowEnd: String = "2026-05-31",
        pendingPurgeAt: Date? = nil,
        previousStatus: TodoStatus? = nil
    ) -> Todo {
        Todo(
            id: id,
            guideId: nil,
            title: "Protected Todo",
            subjectKindOverride: .member,
            subjectMemberIdOverride: subjectMemberId,
            scheduleRule: nil,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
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

    private var protectedMessage: String {
        "This Todo must be retained while its archived member history is protected."
    }

    private func waitForRepositoryTask() async throws {
        try await Task.sleep(for: .milliseconds(20))
    }
}
