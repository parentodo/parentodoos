import Foundation
import Testing
@testable import Parentodo

@Suite("Home visibility")
struct HomeVisibilityTests {
    @Test("hidden categories are excluded from the visible list")
    @MainActor func visibleCategoriesExcludeHidden() {
        let store = FamilyDataStore()
        let hideable = TimeCategory.allCases.filter { $0 != .reschedule }
        let hidden = Set(hideable.prefix(2))

        store.hiddenHomeCategories = hidden

        #expect(store.visibleHomeCategories == hideable.filter { !hidden.contains($0) })
        #expect(!store.visibleHomeCategories.contains(.reschedule))
    }

    @Test("home reports no visible todos when every populated category is hidden")
    @MainActor func hiddenCategoriesDoNotKeepHomePopulated() {
        let store = FamilyDataStore()
        store.todos = [makeTodo(id: "visible-todo", title: "Pending", status: .pending)]

        #expect(store.hasVisibleHomeTodos)

        store.hiddenHomeCategories = Set(TimeCategory.allCases.filter { $0 != .reschedule })

        #expect(store.visibleHomeCategories.isEmpty)
        #expect(!store.hasVisibleHomeTodos)
    }

    @Test("archived list contains only archived todos, ordered by title")
    @MainActor func archivedTodosFilterAndSort() {
        let store = FamilyDataStore()
        store.todos = [
            makeTodo(id: "b", title: "Beta", status: .archived),
            makeTodo(id: "a", title: "Alpha", status: .archived),
            makeTodo(id: "c", title: "Current", status: .pending)
        ]

        #expect(store.archivedTodos.map(\.id) == ["a", "b"])
    }

    @Test("hidden category persistence round-trips through user defaults")
    @MainActor func hiddenCategoriesPersist() {
        let key = FamilyDataStore.hiddenHomeCategoriesKey
        let category = TimeCategory.allCases.first { $0 != .reschedule }
        let original = UserDefaults.standard.stringArray(forKey: key)
        defer {
            if let original {
                UserDefaults.standard.set(original, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        UserDefaults.standard.removeObject(forKey: key)
        #expect(FamilyDataStore.loadHiddenHomeCategories().isEmpty)

        guard let category else {
            Issue.record("no non-reschedule TimeCategory")
            return
        }
        UserDefaults.standard.set([category.rawValue], forKey: key)

        #expect(FamilyDataStore.loadHiddenHomeCategories() == [category])
    }

    private func makeTodo(id: String, title: String, status: TodoStatus) -> Todo {
        Todo(
            id: id, title: title, sortOrder: 0,
            windowStart: "2099-01-01", windowEnd: "2099-01-02", precision: .day,
            dueAt: nil, memo: nil, status: status, completedAt: nil,
            taskType: nil, createdAt: nil
        )
    }
}
