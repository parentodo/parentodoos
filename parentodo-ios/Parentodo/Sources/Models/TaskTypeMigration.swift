import Foundation

/// Migrates existing todos that were created before taskType was introduced.
/// Matches each todo to its source GuideItem to recover the taskType.
enum TaskTypeMigration {

    /// Inspect todos with nil taskType and match them against bundled guides.
    ///
    /// - Parameters:
    ///   - todos: All todos for the family (only nil-taskType todos are processed).
    ///   - guides: All bundled guides to match against.
    /// - Returns: Array of (todoId, taskType) pairs ready for a Firestore batch update.
    ///            Orphaned todos (no matching guide/item) are omitted — callers should treat
    ///            them as Track 1 via the nil safety default in TrackClassifier.
    static func migrateIfNeeded(todos: [Todo], guides: [Guide]) -> [(todoId: String, taskType: TaskType)] {
        // Build a lookup: (guideId, guideItemId) → TaskType
        var lookup: [GuideItemKey: TaskType] = [:]
        for guide in guides {
            for item in guide.items {
                guard let taskType = item.taskType else { continue }
                lookup[GuideItemKey(guideId: guide.id, itemId: item.id)] = taskType
            }
        }

        var results: [(todoId: String, taskType: TaskType)] = []
        for todo in todos {
            // Only migrate todos that have no taskType yet
            guard todo.taskType == nil else { continue }
            guard let guideId = todo.guideId,
                  let itemId = todo.guideItemId else { continue }

            let key = GuideItemKey(guideId: guideId, itemId: itemId)
            guard let resolved = lookup[key] else {
                // Orphaned — no bundled guide match; leave nil (Track 1 safety default applies)
                continue
            }
            results.append((todoId: todo.id, taskType: resolved))
        }
        return results
    }

    // MARK: - Private

    private struct GuideItemKey: Hashable {
        let guideId: String
        let itemId: String
    }
}
