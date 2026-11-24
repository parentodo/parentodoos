import FirebaseFirestore
import Foundation
import Testing
@testable import Parentodo

/// Q-07 (SR-095): the optimistic restore shows the window the restore transaction writes, before the server answers.
/// The rows are functions/test/fixtures/restore-window.json, which TodoRestoreWindowTests checks the payload with.
@Suite("Optimistic restore recomputes the Guide window from the current anchor", .serialized) @MainActor
struct TodoOptimisticRestoreWindowTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("the restore transition carries the server's recomputed window", arguments: TodoRestoreWindowTests.rows)
    func restoreTransitionMatchesServer(row: TodoRestoreWindowTests.Row) throws {
        let archived = try #require(TodoRepository.todoFromTransactionData(id: "todo-1", data: row.todo))
        let transition = try TodoStatusTransitionService().restore(
            todo: archived,
            actorMemberId: "parent-1",
            now: now,
            anchor: Self.anchor(for: archived, row: row)
        )
        expectWindow(transition, row: row, stored: archived)
    }

    @Test("undo delete recomputes the window like restore", arguments: TodoRestoreWindowTests.rows)
    func undoDeleteTransitionMatchesServer(row: TodoRestoreWindowTests.Row) throws {
        var data = row.todo
        data["pending_purge_at"] = Timestamp(date: now.addingTimeInterval(60))
        let archived = try #require(TodoRepository.todoFromTransactionData(id: "todo-1", data: data))
        let transition = try TodoStatusTransitionService().undoDelete(
            todo: archived,
            actorMemberId: "parent-1",
            now: now,
            anchor: Self.anchor(for: archived, row: row)
        )
        expectWindow(transition, row: row, stored: archived)
    }

    @Test("tapping Restore shows the recomputed window before the server answers")
    func storeRestoreShowsRecomputedWindowAtOnce() throws {
        let store = makeStore()
        store.todos = [try archivedBirthDateTodo()]

        store.restoreTodo("todo-1")

        let restored = try #require(store.todos.first)
        #expect(restored.status == .pending)
        #expect(restored.windowStart == "2026-03-20")
        #expect(restored.windowEnd == "2026-04-02")
    }

    @Test("restoring a member mirrors the recomputed window of its pending Guide Todos")
    func memberRestoreMirrorsRecomputedWindow() async throws {
        let store = makeStore(childArchived: true)
        store.todos = [try archivedBirthDateTodo()]

        try await store.restoreMember(memberId: "child-1", restoreTodos: true)

        let restored = try #require(store.todos.first)
        #expect(restored.status == .pending)
        #expect(restored.windowStart == "2026-03-20")
        #expect(restored.windowEnd == "2026-04-02")
    }

    private func expectWindow(_ transition: TodoLifecycleTransition, row: TodoRestoreWindowTests.Row, stored: Todo) {
        #expect(transition.todo.status.rawValue == row.todo["previous_status"] as? String)
        if let expected = row.expected {
            #expect(transition.todo.windowStart == expected["window_start"])
            #expect(transition.todo.windowEnd == expected["window_end"])
            #expect(transition.fields["window_start"] as? String == expected["window_start"])
            #expect(transition.fields["window_end"] as? String == expected["window_end"])
        } else {
            #expect(transition.todo.windowStart == stored.windowStart)
            #expect(transition.todo.windowEnd == stored.windowEnd)
            #expect(transition.fields["window_start"] == nil)
            #expect(transition.fields["window_end"] == nil)
        }
    }

    /// The anchor the store resolves from its Member and Guide subscription models for the fixture's documents.
    private static func anchor(for todo: Todo, row: TodoRestoreWindowTests.Row) -> Date? {
        guard let ref = todo.anchorRef else { return nil }
        let subscription = row.subscription.map { data in
            GuideSubscription(
                id: "sub-1",
                guideId: "guide-1",
                subjectMemberId: data["subject_member_id"] as? String,
                anchorRef: ref,
                guideVersion: 1,
                startedAt: Date(timeIntervalSince1970: 0),
                anchor: (data["anchor"] as? [String: Any]).flatMap { anchor in
                    guard let kind = (anchor["kind"] as? String).flatMap(AnchorKind.init(rawValue:)),
                          let date = anchor["date"] as? String else { return nil }
                    return GuideAnchor(kind: kind, date: date)
                },
                anchorBackfill: (data["anchor_backfill"] as? String).flatMap(GuideAnchorBackfill.init(rawValue:))
            )
        }
        return GuideAnchorResolution.restoreAnchor(
            kind: ref.kind,
            birthCivilDate: row.member?["birth_civil_date"] as? String,
            subscription: subscription
        )
    }

    private func archivedBirthDateTodo() throws -> Todo {
        let row = try #require(TodoRestoreWindowTests.rows.first {
            $0.name == "a pending Guide Todo is recomputed from the changed birth date"
        })
        return try #require(TodoRepository.todoFromTransactionData(id: "todo-1", data: row.todo))
    }

    private func makeStore(childArchived: Bool = false) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: MockTodoRepository(), familyRepo: MockFamilyRepository())
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: MemberRole.parent.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            ),
            FamilyMemberInfo(
                id: "child-1",
                name: "Child",
                role: MemberRole.child.rawValue,
                gender: "female",
                isBorn: true,
                birthDate: nil,
                birthCivilDate: "2026-01-20",
                archivedAt: childArchived ? now : nil,
                archivedBy: childArchived ? "parent-1" : nil
            )
        ]
        return store
    }
}
