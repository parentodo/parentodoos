import SwiftUI

extension HomeView {
    var selectionHeader: some View {
        HomeSelectionHeader(
            selectedCount: selectedExistingIds.count,
            onSelectAll: toggleSelectAll,
            onCancel: exitSelectionMode
        )
    }

    var selectedExistingIds: Set<String> {
        selectedTodoIds.intersection(Set(store.todos.map(\.id)))
    }

    private var visibleTodoIds: Set<String> {
        Set(store.rescheduleItems.map(\.id))
            .union(store.visibleHomeCategories.flatMap { store.todosFor($0).map(\.id) })
    }

    func enterSelectionMode() {
        withAnimation(.spring()) {
            isSelectionMode = true
            selectedTodoIds = []
        }
    }

    private func exitSelectionMode() {
        withAnimation(.spring()) {
            isSelectionMode = false
            selectedTodoIds = []
        }
    }

    func toggleSelection(_ id: String) {
        withAnimation(.spring()) {
            if selectedTodoIds.contains(id) {
                selectedTodoIds.remove(id)
            } else {
                selectedTodoIds.insert(id)
            }
        }
    }

    private func toggleSelectAll() {
        withAnimation(.spring()) {
            selectedTodoIds = selectedExistingIds.count == visibleTodoIds.count ? [] : visibleTodoIds
        }
    }

    func completeSelectedTodos() {
        for todo in store.todos where selectedExistingIds.contains(todo.id) && todo.status == .pending {
            store.toggleTodo(todo.id)
        }
        exitSelectionMode()
    }

    func archiveSelectedTodos() {
        for todo in store.todos where selectedExistingIds.contains(todo.id) && lifecycleViewModel.canArchive(todo) {
            lifecycleViewModel.archive(todo, store: store)
        }
        exitSelectionMode()
    }
}
