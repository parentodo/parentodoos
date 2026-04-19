import Foundation
import Testing
@testable import Parentodo

// Regression coverage for HomeView row identity rules.
//
// Background: a previous fix used `.id(store.todosRevision)` on the LazyVStack
// to force a full teardown whenever todos mutated — it masked a bug where a
// todo moving between sibling ForEach blocks (e.g., today -> reschedule)
// produced a stale row because the sibling ForEach identities collided.
//
// The current fix keeps each row's ForEach identity disjoint by prefixing with
// the section name (via `IdentifiedTodoRow`), so the parent container no
// longer needs `.id(todosRevision)` — scroll position and expansion state
// survive a `todos` mutation.

@Suite("HomeView Row Identity")
struct HomeViewIdentityTests {
    private func make(
        _ id: String,
        status: TodoStatus = .open,
        windowStart: String = "2026-01-01",
        sortOrder: Int = 0
    ) -> Todo {
        Todo(
            id: id,
            guideId: nil,
            guideItemId: nil,
            title: id,
            assignedMemberId: "m1",
            scheduleRule: nil,
            userDeltaDays: 0,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: "2026-01-08",
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    // Stale-label regression: an item's renderIdentity must change whenever it
    // moves between sibling sections. Today's sibling structure drives this via
    // (a) the section prefix and (b) the windowStart/sortOrder/status fields
    // baked into renderIdentity.
    @Test("Sibling section prefixes produce disjoint row identities")
    func siblingIdentitiesDisjoint() {
        let todo = make("t1")
        let reschedule = IdentifiedTodoRow(sectionPrefix: "reschedule", todo: todo)
        let today = IdentifiedTodoRow(sectionPrefix: "Today", todo: todo)
        #expect(reschedule.id != today.id)
        #expect(reschedule.id.hasPrefix("reschedule:"))
        #expect(today.id.hasPrefix("Today:"))
    }

    // Stale-label regression: status/window mutations on the same todo.id must
    // still produce a distinct render identity so SwiftUI tears the row down.
    @Test("renderIdentity changes when status or window shifts")
    func renderIdentityReflectsMutation() {
        let open = make("t1", status: .open)
        let done = make("t1", status: .done)
        #expect(open.renderIdentity != done.renderIdentity)

        let early = make("t1", windowStart: "2026-01-01")
        let late = make("t1", windowStart: "2026-02-15")
        #expect(early.renderIdentity != late.renderIdentity)
    }

    // Expansion-state regression: IdentifiedTodoRow.id is stable across
    // todosRevision bumps as long as the underlying Todo fields are unchanged.
    // Previously `.id(todosRevision)` on the LazyVStack would destroy every
    // row (and therefore collapse the expansion panel) on every bump — this
    // asserts the row identity no longer depends on a monotonic counter.
    @Test("Row identity is stable when the todo itself is unchanged")
    func rowIdentityStableAcrossRevisionBumps() {
        let todo = make("t1")
        let first = IdentifiedTodoRow(sectionPrefix: "Today", todo: todo)
        let second = IdentifiedTodoRow(sectionPrefix: "Today", todo: todo)
        #expect(first.id == second.id)
    }
}
