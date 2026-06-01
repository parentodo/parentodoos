import Testing
import Foundation
@testable import Parentodo

@Suite("TodoRepository mapping")
struct TodoRepositoryMappingTests {

    private func todoData(_ overrides: [String: Any] = [:]) -> [String: Any] {
        var data: [String: Any] = [
            "title": "Decoded Todo",
            "window_start": "2026-05-01",
            "window_end": "2026-05-03",
            "precision": Precision.week.rawValue,
            "status": TodoStatus.pending.rawValue,
            "shift_intent": ["kind": "none"],
            "sort_order": 7
        ]
        overrides.forEach { key, value in
            data[key] = value
        }
        return data
    }

    @Test("Todo decoding ignores legacy assignee, guide-item, and day-delta fields while mapping audit actors")
    @MainActor func todoDecodingIgnoresLegacyFields() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-legacy", data: todoData([
            "guide_id": "guide-1",
            "guide_item_id": "legacy-item",
            "source_guide_item_id": "source-item",
            "assigned_member_id": "legacy-member",
            "user_delta_days": 42,
            "subscription_id": "sub-1",
            "updated_by": "member-updater",
            "completed_by": "member-completer"
        ])))

        #expect(todo.subjectKind == .family)
        #expect(todo.subjectMemberId == nil)
        #expect(todo.persistenceContract.subscriptionId == "sub-1")
        #expect(todo.persistenceContract.shiftIntent == .none)
        #expect(todo.renderIdentity == "todo-legacy|2026-05-01|2026-05-03|7|pending")
        #expect(todo.updatedBy == "member-updater")
        #expect(todo.completedBy == "member-completer")
        #expect(todo.activitySnapshot.updatedBy == "member-updater")
        #expect(todo.activitySnapshot.completedBy == "member-completer")
    }

    @Test("Todo decoding maps persisted audit actor metadata")
    @MainActor func todoDecodingMapsAuditActorMetadata() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-audit", data: todoData([
            "updated_by": "member-updater",
            "completed_by": "member-completer"
        ])))

        #expect(todo.updatedBy == "member-updater")
        #expect(todo.completedBy == "member-completer")
        #expect(todo.activitySnapshot.updatedBy == "member-updater")
        #expect(todo.activitySnapshot.completedBy == "member-completer")
    }

    @Test("Todo decoding treats missing audit actor metadata as nil")
    @MainActor func todoDecodingAllowsMissingAuditActorMetadata() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-missing-audit", data: todoData()))

        #expect(todo.updatedBy == nil)
        #expect(todo.completedBy == nil)
        #expect(todo.activitySnapshot.updatedBy == nil)
        #expect(todo.activitySnapshot.completedBy == nil)
    }

    @Test("Todo decoding treats cleared audit actor metadata as nil")
    @MainActor func todoDecodingAllowsClearedAuditActorMetadata() throws {
        let repo = TodoRepository()
        let todo = try #require(repo.todoFromData(id: "todo-cleared-audit", data: todoData([
            "updated_by": NSNull(),
            "completed_by": NSNull()
        ])))

        #expect(todo.updatedBy == nil)
        #expect(todo.completedBy == nil)
        #expect(todo.activitySnapshot.updatedBy == nil)
        #expect(todo.activitySnapshot.completedBy == nil)
    }

    @Test("Todo projection uses subject fields instead of legacy assignee fallback")
    func todoProjectionUsesSubjectFieldsOnly() throws {
        let todo = Todo(
            id: "todo-subject",
            guideId: "guide-1",
            subscriptionId: "sub-1",
            title: "Subject Todo",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "subject-member",
            anchorRef: AnchorRef(memberId: "subject-member", kind: .birthDate),
            scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            shiftIntent: .none,
            guideVersion: 2,
            sortOrder: 1,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-02",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )

        #expect(todo.subjectKind == .member)
        #expect(todo.subjectMemberId == "subject-member")
        #expect(todo.persistenceContract.anchorRef?.memberId == "subject-member")
        #expect(todo.activitySnapshot.subjectMemberId == "subject-member")
        try todo.persistenceContract.validatePersistence()
    }
}
