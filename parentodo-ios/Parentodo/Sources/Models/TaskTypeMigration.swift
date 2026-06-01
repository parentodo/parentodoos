import Foundation

/// Legacy guide item identity is no longer part of the runtime Todo contract,
/// so Phase 1 does not infer task types from historical guide item fields.
enum TaskTypeMigration {

    /// Inspect todos with nil taskType. Without runtime guide item identity,
    /// callers keep the nil safety default in TrackClassifier.
    static func migrateIfNeeded(todos: [Todo], guides: [Guide]) -> [(todoId: String, taskType: TaskType)] {
        _ = todos
        _ = guides
        return []
    }
}
