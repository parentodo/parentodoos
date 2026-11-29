import FirebaseFirestore
import Foundation
import Testing
@testable import Parentodo

@Suite("TodoRepository custom Todo edit", .serialized, .tags(.integration))
struct TodoRepositoryTodoEditIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else { throw TodoEditEmulatorSkip() }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("edits a seeded custom Todo and leaves the rest of the document untouched")
    @MainActor func editsCustomTodo() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "todo-edit")
        defer { fixture.signOut() }
        let support = try ProjectionFixtureSupport(familyId: fixture.familyId)
        let todoId = "custom-" + String(
            UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(40)
        )
        let path = "family/\(fixture.familyId)/todos/\(todoId)"
        try await support.patch(
            "todos",
            todoId,
            Self.seededCustomTodo(actorMemberId: fixture.parentMemberId)
        )
        let before = try await support.transport.read(path: path)

        try await TodoRepository().updateCustomTodoDetails(
            familyId: fixture.familyId,
            todoId: todoId,
            title: "Brush teeth",
            memo: "Morning and night",
            actorMemberId: fixture.parentMemberId
        )

        let after = try await support.transport.read(path: path)
        #expect(after["title"] as? String == "Brush teeth")
        #expect(after["memo"] as? String == "Morning and night")
        #expect(after["updated_by"] as? String == fixture.parentMemberId)
        #expect(after["updated_at"] is Date)
        #expect(after["status"] as? String == before["status"] as? String)
        #expect(after["window_start"] as? String == before["window_start"] as? String)
        #expect(after["sort_order"] as? Int == before["sort_order"] as? Int)
        #expect((after["shift_intent"] as? [String: Any])?["kind"] as? String == "pinned")
    }

    @Test("SR-074: the edit transaction refuses a changed window that ends before today and keeps an unchanged one")
    @MainActor func editTransactionRefusesAPastWindow() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "todo-edit-past")
        defer { fixture.signOut() }
        let support = try ProjectionFixtureSupport(familyId: fixture.familyId)
        let hex = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
        let todoId = "custom-" + String(hex.prefix(40))
        let path = "family/\(fixture.familyId)/todos/\(todoId)"
        try await support.patch("todos", todoId, Self.seededCustomTodo(actorMemberId: fixture.parentMemberId))
        func edit(title: String, start: String, end: String) -> TodoDetailsEdit {
            TodoDetailsEdit(
                familyId: fixture.familyId, todoId: todoId, title: title, memo: nil,
                window: TodoDetailsWindow(start: start, end: end, precision: .day, dueAt: nil, today: "2026-11-24"),
                subject: nil, actorMemberId: fixture.parentMemberId
            )
        }

        var refusal: Error?
        do {
            try await TodoRepository().updateCustomTodoDetails(edit(title: "Moved", start: "2026-11-23", end: "2026-11-23"))
        } catch {
            refusal = error
        }
        if case .scheduleInPast? = refusal as? TodoLifecycleAPIError {} else {
            Issue.record("expected scheduleInPast, got \(String(describing: refusal))")
        }
        let refused = try await support.transport.read(path: path)
        #expect(refused["title"] as? String == "Original title")
        #expect(refused["window_start"] as? String == "2026-11-01")
        #expect(refused["window_end"] as? String == "2026-11-07")

        try await TodoRepository().updateCustomTodoDetails(edit(title: "Renamed", start: "2026-11-01", end: "2026-11-07"))

        let kept = try await support.transport.read(path: path)
        #expect(kept["title"] as? String == "Renamed")
        #expect(kept["window_end"] as? String == "2026-11-07")
    }

    private static func seededCustomTodo(actorMemberId: String) -> [String: Any] {
        [
            "title": "Original title",
            "guide_id": NSNull(),
            "source_guide_id": NSNull(),
            "source_guide_item_id": NSNull(),
            "subscription_id": NSNull(),
            "guide_version": NSNull(),
            "subject_kind": "family",
            "subject_member_id": NSNull(),
            "anchor_ref": NSNull(),
            "anchor_offset": NSNull(),
            "schedule_rule": NSNull(),
            "shift_intent": [
                "kind": "pinned", "start": "2026-11-01",
                "end": "2026-11-07", "precision": "day"
            ],
            "sort_order": 9_007_199_254_740_991,
            "window_start": "2026-11-01",
            "window_end": "2026-11-07",
            "precision": "day",
            "due_at": NSNull(),
            "status": "pending",
            "memo": NSNull(),
            "completed_at": NSNull(),
            "completed_by": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull(),
            "task_type": NSNull(),
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "updated_at": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "updated_by": actorMemberId
        ]
    }
}

private struct TodoEditEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
