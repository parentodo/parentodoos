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
            status: .deleted,
            subjectMemberId: "child-1",
            pendingPurgeAt: now,
            previousStatus: .pending
        )]
        #expect(!viewModel.canPerformSecondaryLifecycleAction(store.todos[0], store: store))
        viewModel.performSecondaryLifecycleAction(store.todos[0], store: store)
        try await waitForRepositoryTask()
        #expect(store.todos[0].status == .deleted)
        #expect(viewModel.errorMessage == protectedMessage)
        #expect(!repo.undoDeleteCalled)
    }

    @MainActor
    private func makeStore(repo: MockTodoRepository) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo)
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
                archivedAt: now,
                archivedBy: "parent-1"
            )
        ]
        return store
    }

    private func makeTodo(
        status: TodoStatus,
        subjectMemberId: String,
        pendingPurgeAt: Date? = nil,
        previousStatus: TodoStatus? = nil
    ) -> Todo {
        Todo(
            id: "todo-1",
            guideId: nil,
            title: "Protected Todo",
            subjectKindOverride: .member,
            subjectMemberIdOverride: subjectMemberId,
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
            deletedAt: status == .deleted ? now : nil,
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
