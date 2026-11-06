import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore todo mutations")
struct FamilyDataStoreTodoMutationTests {
    @Test("toggleTodo persists the supplied occurrence and clears it on undo")
    @MainActor func toggleTodoOptimistic() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeShiftTodo(id: "t1", status: .pending)]

        store.toggleTodo("t1", occurredOn: "2026-08-05")
        await Task.yield()

        #expect(store.todos[0].status == .done)
        #expect(store.todos[0].completedAt != nil)
        #expect(store.todos[0].completedBy == "parent-1")
        #expect(store.todos[0].occurredOn == "2026-08-05")
        #expect(repo.capturedOccurredOn == "2026-08-05")

        store.toggleTodo("t1")
        await Task.yield()

        #expect(store.todos[0].status == .pending)
        #expect(store.todos[0].completedAt == nil)
        #expect(store.todos[0].completedBy == nil)
        #expect(store.todos[0].occurredOn == nil)
        #expect(repo.capturedOccurredOn == nil)
        store.toggleTodo("t1", occurredOn: nil)
        #expect(store.todos[0].status == .done)
        #expect(store.todos[0].occurredOn == nil)
    }

    @Test("toggleTodo rejects archived status before repository write")
    @MainActor func toggleTodoRejectsArchivedBeforeRepositoryWrite() {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeShiftTodo(id: "t1", status: .archived)]

        store.toggleTodo("t1")

        #expect(store.todos[0].status == .archived)
        #expect(store.lastError == "Choose a pending or completed Todo before saving this status change.")
        #expect(repo.toggleCalled == false)
    }

    @Test("toggleTodo does nothing for unknown id")
    @MainActor func toggleTodoUnknownId() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeShiftTodo(id: "t1")]

        store.toggleTodo("nonexistent")
        #expect(store.todos[0].status == .pending)
    }

    @Test("toggleTodo does nothing without familyId")
    @MainActor func toggleTodoNoFamilyId() {
        let store = FamilyDataStore()
        store.todos = [makeShiftTodo(id: "t1")]

        store.toggleTodo("t1")
        #expect(store.todos[0].status == .pending)
    }

    @Test("softDeleteTodo archives optimistically")
    @MainActor func softDeleteOptimistic() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.familyId = "test-fam"
        configureActor(store)
        store.todos = [makeShiftTodo(id: "t1")]

        store.softDeleteTodo("t1")
        #expect(store.todos[0].status == .archived)
    }

    @Test("softDeleteTodo does nothing for unknown id")
    @MainActor func softDeleteUnknownId() {
        let store = FamilyDataStore()
        store.familyId = "test-fam"
        store.todos = [makeShiftTodo(id: "t1")]

        store.softDeleteTodo("nonexistent")
        #expect(store.todos[0].status == .pending)
    }

    @Test("softDeleteTodo does nothing without familyId")
    @MainActor func softDeleteNoFamilyId() {
        let store = FamilyDataStore()
        store.todos = [makeShiftTodo(id: "t1")]

        store.softDeleteTodo("t1")
        #expect(store.todos[0].status == .pending)
    }

}
