import Foundation
import Observation

@Observable @MainActor
final class HomeViewModel {
    var todos: [TodoItem]

    init(todos: [TodoItem] = HardcodedData.sampleTodos) {
        self.todos = todos
    }

    // MARK: - Filtered Data

    static let nonRescheduleCategories = TimeCategory.allCases.filter {
        $0 != .reschedule
    }

    var rescheduleItems: [TodoItem] {
        todos.filter { $0.timeCategory == .reschedule }
    }

    func todosFor(_ category: TimeCategory) -> [TodoItem] {
        todos.filter { $0.timeCategory == category }
    }

    // MARK: - Mutations

    func toggleTodo(_ id: UUID) {
        if let index = todos.firstIndex(where: { $0.id == id }) {
            todos[index].isCompleted.toggle()
        }
    }
}
