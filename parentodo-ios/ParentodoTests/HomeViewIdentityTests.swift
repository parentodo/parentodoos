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
        status: TodoStatus = .pending,
        windowStart: String = "2026-01-01",
        windowEnd: String = "2026-01-08",
        sortOrder: Int = 0
    ) -> Todo {
        Todo(
            id: id,
            guideId: nil,
            title: id,
            scheduleRule: nil,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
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
        let pending = make("t1", status: .pending)
        let done = make("t1", status: .done)
        #expect(pending.renderIdentity != done.renderIdentity)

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
    @Test("Visible Todo interval status is derived from raw Todos")
    @MainActor func visibleTodoIntervalStatusIsReadTimeOnly() {
        let predecessor = makeIntervalTodo(
            "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01"
        )
        let todo = makeIntervalTodo(
            "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-05-05",
            minInterval: DateComponents(day: 10)
        )
        let store = FamilyDataStore()
        store.todos = [predecessor, todo]

        #expect(store.intervalStatus(for: todo) == .violated)
    }

    private func makeIntervalTodo(
        _ id: String,
        sortOrder: Int,
        windowStart: String,
        minInterval: DateComponents? = nil
    ) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            subscriptionId: "subscription-1",
            title: id,
            scheduleRule: ScheduleRule(
                distance: DateComponents(day: sortOrder),
                minIntervalFromPrevious: minInterval
            ),
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowStart,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
    @Test("Visible Todo window projection uses cached fallback without an anchor")
    @MainActor func visibleTodoWindowProjectionUsesCachedFallback() {
        let todo = make("t1", windowStart: "2026-03-01", windowEnd: "2026-03-01")
        let store = FamilyDataStore()
        store.todos = [todo]

        let resolution = store.windowResolution(for: todo, anchor: nil)

        #expect(resolution.window.windowStart == "2026-03-01")
        #expect(resolution.diagnostic == .missingScheduleSource)
    }
}
