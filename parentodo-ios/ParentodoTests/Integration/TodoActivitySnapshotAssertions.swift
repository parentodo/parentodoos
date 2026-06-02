import Testing
import Foundation

func assertTodoActivitySnapshotComplete(
    _ snapshot: [String: Any],
    actorMemberId: String? = nil
) {
    let requiredKeys = [
        "todo_id",
        "title",
        "status",
        "window_start",
        "window_end",
        "precision",
        "shift_intent",
        "subject_kind",
        "subject_member_id",
        "guide_id",
        "guide_version",
        "subscription_id",
        "updated_by",
        "completed_by",
        "completed_at"
    ]
    for key in requiredKeys {
        #expect(snapshot.keys.contains(key), "Missing activity snapshot key: \(key)")
    }
    #expect(snapshot["todo_id"] is String)
    #expect(snapshot["title"] is String)
    #expect(snapshot["status"] is String)
    #expect(snapshot["window_start"] is String)
    #expect(snapshot["window_end"] is String)
    #expect(snapshot["precision"] is String)
    #expect(snapshot["shift_intent"] is [String: Any])
    #expect(snapshot["subject_kind"] is String)
    if let actorMemberId {
        #expect(snapshot["updated_by"] as? String == actorMemberId)
    } else {
        #expect(snapshot["updated_by"] is String)
    }
}
