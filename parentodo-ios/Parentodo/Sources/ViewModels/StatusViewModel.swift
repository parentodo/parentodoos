import Foundation
import Observation

@Observable @MainActor
final class StatusViewModel {
    let completedTodos: Int
    let totalTodos: Int

    init(
        completedTodos: Int = HardcodedData.completedTodos,
        totalTodos: Int = HardcodedData.totalTodos
    ) {
        self.completedTodos = completedTodos
        self.totalTodos = totalTodos
    }

    var completionPercentage: Int {
        guard totalTodos > 0 else { return 0 }
        return completedTodos * 100 / totalTodos
    }

    var completionRatio: Double {
        guard totalTodos > 0 else { return 0 }
        return Double(completedTodos) / Double(totalTodos)
    }
}
