import Foundation
import Testing
import FirebaseFirestore
@testable import Parentodo

@Suite("TodoRepository civil mapping")
struct TodoRepositoryCivilMappingTests {
    @Test("canonical civil dates and precision round-trip without timezone conversion")
    @MainActor func canonicalCivilDateRoundTrip() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-civil", data: todoData()))

        #expect(todo.windowStart == "2026-05-01")
        #expect(todo.windowEnd == "2026-05-03")
        #expect(todo.precision == .week)
        #expect(todo.persistenceContract.shiftIntent == .pinned(
            start: "2026-05-01", end: "2026-05-03", precision: .week
        ))
    }

    @Test("canonical and legacy owner fields accept matching values and reject conflicts")
    @MainActor func ownerFieldCompatibility() {
        let repo = TodoRepository()
        let canonical = repo.decodeAnchorRef(["owner_member_id": "child-1", "kind": "birth_date"])
        let legacy = repo.decodeAnchorRef(["member_id": "child-1", "kind": "birth_date"])
        let matching = repo.decodeAnchorRef([
            "owner_member_id": "child-1", "member_id": "child-1", "kind": "birth_date"
        ])
        let conflict = repo.decodeAnchorRef([
            "owner_member_id": "child-1", "member_id": "child-2", "kind": "birth_date"
        ])
        let encoded = repo.encodeAnchorRef(AnchorRef(ownerMemberId: "child-1", kind: .birthDate))

        #expect(canonical == AnchorRef(ownerMemberId: "child-1", kind: .birthDate))
        #expect(legacy == canonical)
        #expect(matching == canonical)
        #expect(conflict == nil)
        #expect(encoded["owner_member_id"] as? String == "child-1")
        #expect(encoded["member_id"] == nil)
    }

    @Test("legacy timestamp windows decode to canonical civil strings")
    @MainActor func legacyTimestampWindowMapping() throws {
        let repo = TodoRepository()
        let startDate = try #require(Date.fromISODateString("2026-05-01"))
        let endDate = try #require(Date.fromISODateString("2026-05-03"))
        let decoded = repo.decodeShiftIntent([
            "kind": "pinned",
            "window_start": Timestamp(date: startDate),
            "window_end": Timestamp(date: endDate),
            "precision": Precision.week.rawValue
        ])

        #expect(decoded == .pinned(start: "2026-05-01", end: "2026-05-03", precision: .week))
    }

    @Test("conflicting pinned windows and unsafe ordering are rejected")
    func unsafeWindowInputsAreRejected() throws {
        let reversed = ShiftIntent.pinned(start: "2026-05-03", end: "2026-05-01", precision: .week)
        #expect((try? JSONEncoder().encode(reversed)) == nil)

        let conflicting = try JSONSerialization.data(withJSONObject: [
            "kind": "pinned", "start": "2026-05-01", "windowStart": "2026-05-02",
            "end": "2026-05-03", "precision": Precision.week.rawValue
        ])
        #expect((try? JSONDecoder().decode(ShiftIntent.self, from: conflicting)) == nil)
    }

    @Test("custom Todo projection has pinned window and no synthesized schedule or lifecycle")
    @MainActor func customTodoProjectionHasNoFallbacks() throws {
        let repo = TodoRepository()
        let data = try repo.customTodoData(
            title: "Custom", subjectKind: .family, memberId: nil, guideId: nil,
            windowStart: "2026-05-01", windowEnd: "2026-05-03", precision: .week,
            dueAt: nil, actorMemberId: "parent-1"
        )
        let shift = try #require(data["shift_intent"] as? [String: Any])

        #expect(shift["kind"] as? String == "pinned")
        #expect(shift["start"] as? String == "2026-05-01")
        #expect(shift["end"] as? String == "2026-05-03")
        #expect(shift["precision"] as? String == Precision.week.rawValue)
        #expect(data["anchor_ref"] is NSNull)
        #expect(data["schedule_rule"] is NSNull)
        #expect(data["completed_at"] is NSNull)
        #expect(data["archived_at"] is NSNull)
        #expect(data["deleted_at"] is NSNull)
    }

    @Test("activity mapping preserves sorted unique targets and canonical snapshots")
    @MainActor func activityMappingPreservesContract() {
        let repo = TodoRepository()
        let before = makeActivityTodo(
            id: "todo-b", memberId: "member-b", subscriptionId: "sub-b",
            start: "2026-05-03", end: "2026-05-03", precision: .day
        )
        let after = makeActivityTodo(
            id: "todo-a", memberId: "member-a", subscriptionId: "sub-a",
            start: "2026-05-01", end: "2026-05-03", precision: .week, status: .done
        )
        var data = repo.activityData(
            action: .todoDone, actorMemberId: "parent-1",
            before: [before, before], after: [after, before]
        )
        data["created_at"] = Timestamp(date: Date(timeIntervalSince1970: 100))

        let activity = repo.activityFromData(id: "activity-1", data: data)
        #expect(activity?.actorMemberId == "parent-1")
        #expect(activity?.previousStatus == .pending)
        #expect(activity?.targetTodoIds == ["todo-a", "todo-b"])
        #expect(activity?.targetMemberIds == ["member-a", "member-b"])
        #expect(activity?.targetSubscriptionIds == ["sub-a", "sub-b"])
        #expect(activity?.beforeSnapshot.map(\.todoId) == ["todo-b", "todo-b"])
        #expect(activity?.afterSnapshot.map(\.todoId) == ["todo-a", "todo-b"])
        #expect(activity?.afterSnapshot.first?.windowStart == "2026-05-01")
        #expect(activity?.afterSnapshot.first?.shiftIntent == .pinned(
            start: "2026-05-01", end: "2026-05-03", precision: .week
        ))
    }

    private func makeActivityTodo(
        id: String,
        memberId: String,
        subscriptionId: String,
        start: String,
        end: String,
        precision: Precision,
        status: TodoStatus = .pending
    ) -> Todo {
        Todo(
            id: id, subscriptionId: subscriptionId, title: id,
            subjectKindOverride: .member, subjectMemberIdOverride: memberId,
            shiftIntent: .pinned(start: start, end: end, precision: precision),
            sortOrder: 1, windowStart: start, windowEnd: end, precision: precision,
            dueAt: nil, memo: nil, status: status, completedAt: nil,
            taskType: nil, createdAt: nil
        )
    }

    private func todoData() -> [String: Any] {
        [
            "title": "Decoded Todo", "window_start": "2026-05-01",
            "window_end": "2026-05-03", "precision": Precision.week.rawValue,
            "status": TodoStatus.pending.rawValue,
            "shift_intent": [
                "kind": "pinned", "start": "2026-05-01", "end": "2026-05-03",
                "precision": Precision.week.rawValue
            ], "sort_order": 7
        ]
    }
}
