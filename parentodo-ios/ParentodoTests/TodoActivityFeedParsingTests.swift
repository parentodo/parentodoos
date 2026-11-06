import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Activity feed parsing")
struct TodoActivityFeedParsingTests {
    @Test("live activity parsing enforces canonical actor and drops invalid snapshots")
    @MainActor func liveActivityParsingRejectsInvalidActivitiesAndDropsInvalidSnapshots() throws {
        let repo = TodoRepository()
        let required: [String: Any] = [
            "action": TodoActivityAction.todoDone.rawValue,
            "created_by": "canonical-actor",
            "target_todo_ids": ["todo-1"],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 100))
        ]

        for key in ["action", "created_by", "target_todo_ids", "created_at"] {
            var missing = required
            missing.removeValue(forKey: key)
            #expect(repo.activityFromData(id: "missing-\(key)", data: missing) == nil)
        }
        var invalidAction = required
        invalidAction["action"] = "not-a-real-action"
        #expect(repo.activityFromData(id: "invalid-action", data: invalidAction) == nil)

        var malformedSnapshot = required
        malformedSnapshot["before_snapshot"] = [[
            "todo_id": "todo-1",
            "title": "Incomplete",
            "status": TodoStatus.pending.rawValue
        ]]
        let parsed = try #require(repo.activityFromData(id: "valid-activity", data: malformedSnapshot))
        #expect(parsed.targetTodoIds == ["todo-1"])
        #expect(parsed.beforeSnapshot.isEmpty)
    }

    @Test("activity parsing supports legacy actor alias and prefers transition actor identity")
    @MainActor func activityParsingSupportsTransitionActorFields() throws {
        let repo = TodoRepository()
        let base: [String: Any] = [
            "action": TodoActivityAction.todoDone.rawValue,
            "target_todo_ids": ["todo-1"],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 100))
        ]

        var emptyCanonical = base
        emptyCanonical["created_by"] = ""
        #expect(repo.activityFromData(id: "empty-canonical", data: emptyCanonical) == nil)

        var aliasOnly = base
        aliasOnly["actor_member_id"] = "legacy-actor"
        #expect(try #require(repo.activityFromData(id: "alias-only", data: aliasOnly)).actorMemberId == "legacy-actor")

        var nonStringCanonical = base
        nonStringCanonical["created_by"] = 42
        #expect(repo.activityFromData(id: "non-string-canonical", data: nonStringCanonical) == nil)

        var conflicting = base
        conflicting["created_by"] = "canonical-actor"
        conflicting["actor_member_id"] = "legacy-actor"
        #expect(try #require(repo.activityFromData(id: "conflicting-actors", data: conflicting)).actorMemberId == "legacy-actor")

        var duplicatedAlias = base
        duplicatedAlias["created_by"] = "canonical-actor"
        duplicatedAlias["actor_member_id"] = "canonical-actor"
        #expect(try #require(repo.activityFromData(id: "duplicated-alias", data: duplicatedAlias)).actorMemberId == "canonical-actor")
    }

    @Test("activity mapping preserves actor snapshots and recalculation progress")
    @MainActor func activityMappingPreservesActorSnapshotAndRecalculationProgress() throws {
        let repo = TodoRepository()
        let activity = try #require(repo.activityFromData(id: "recalculation", data: [
            "action": TodoActivityAction.memberAnchorRecalculated.rawValue,
            "created_by": "system",
            "actor_name": "Persisted System Name",
            "target_todo_ids": [],
            "before_snapshot": [],
            "after_snapshot": [],
            "summary": [
                "target_count": 5,
                "changed": 2,
                "noop": 1,
                "skipped": 2
            ],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 100))
        ]))

        #expect(activity.actorMemberId == nil)
        #expect(activity.actorName == "Persisted System Name")
        #expect(activity.recalculationSummary == TodoActivityRecalculationSummary(
            targetCount: 5,
            changedCount: 2,
            noopCount: 1,
            skippedCount: 2
        ))

        let legacy = try #require(repo.activityFromData(id: "legacy", data: [
            "action": TodoActivityAction.todoDone.rawValue,
            "created_by": "legacy-member",
            "target_todo_ids": [],
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 100))
        ]))
        #expect(legacy.actorName == nil)
        #expect(legacy.actorMemberId == "legacy-member")
    }

}
