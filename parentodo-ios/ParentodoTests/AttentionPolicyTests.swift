import Testing
import Foundation
@testable import Parentodo

// MARK: - AttentionPolicy Tests

@Suite("AttentionPolicy")
struct AttentionPolicyTests {

    // MARK: - Helpers

    private func makeTodo(
        id: String = "todo-1",
        windowStart: String,
        windowEnd: String,
        status: TodoStatus = .open,
        precision: Precision = .week
    ) -> Todo {
        Todo(
            id: id,
            guideId: "g1",
            guideItemId: "gi1",
            title: "Test Todo",
            assignedMemberId: "m1",
            scheduleRule: nil,
            userDeltaDays: 0,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil
        )
    }

    // MARK: - Exact Day Todo

    @Test("exact day todo produces single exactDay event")
    func exactDayTodo() {
        let todo = makeTodo(windowStart: "2026-06-15", windowEnd: "2026-06-15")
        let events = AttentionPolicy.events(for: todo)

        #expect(events.count == 1)
        #expect(events.first?.kind == .exactDay)
        #expect(events.first?.priority == .high)
        #expect(events.first?.todoId == "todo-1")
        #expect(events.first?.todoTitle == "Test Todo")
    }

    // MARK: - Fuzzy Window Todo

    @Test("fuzzy window todo produces escalating events")
    func fuzzyWindowEvents() {
        // 10-day window: enough for all event types
        let todo = makeTodo(windowStart: "2026-06-01", windowEnd: "2026-06-11")
        let events = AttentionPolicy.events(for: todo)

        let kinds = events.map(\.kind)
        #expect(kinds.contains(.preview))
        #expect(kinds.contains(.windowOpen))
        #expect(kinds.contains(.nudge))
        #expect(kinds.contains(.closingSoon))
        #expect(kinds.contains(.overdue))
    }

    @Test("preview event is 2 days before window start")
    func previewDate() {
        let todo = makeTodo(windowStart: "2026-06-10", windowEnd: "2026-06-20")
        let events = AttentionPolicy.events(for: todo)
        let preview = events.first { $0.kind == .preview }

        #expect(preview != nil)
        #expect(preview?.date.isoDateString == "2026-06-08")
        #expect(preview?.priority == .low)
    }

    @Test("windowOpen event is on start date")
    func windowOpenDate() {
        let todo = makeTodo(windowStart: "2026-06-10", windowEnd: "2026-06-20")
        let events = AttentionPolicy.events(for: todo)
        let open = events.first { $0.kind == .windowOpen }

        #expect(open != nil)
        #expect(open?.date.isoDateString == "2026-06-10")
        #expect(open?.priority == .medium)
    }

    @Test("nudge event is at midpoint")
    func nudgeAtMidpoint() {
        let todo = makeTodo(windowStart: "2026-06-01", windowEnd: "2026-06-11")
        let events = AttentionPolicy.events(for: todo)
        let nudge = events.first { $0.kind == .nudge }

        #expect(nudge != nil)
        // 10-day window midpoint = 5 days from start
        #expect(nudge?.date.isoDateString == "2026-06-06")
    }

    @Test("closingSoon event is 2 days before window end for windows > 4 days")
    func closingSoonEvent() {
        let todo = makeTodo(windowStart: "2026-06-01", windowEnd: "2026-06-10")
        let events = AttentionPolicy.events(for: todo)
        let closing = events.first { $0.kind == .closingSoon }

        #expect(closing != nil)
        #expect(closing?.date.isoDateString == "2026-06-08")
        #expect(closing?.priority == .high)
    }

    @Test("closingSoon not generated for short windows (≤ 4 days)")
    func noClosingSoonForShortWindow() {
        let todo = makeTodo(windowStart: "2026-06-01", windowEnd: "2026-06-04")
        let events = AttentionPolicy.events(for: todo)
        let closing = events.first { $0.kind == .closingSoon }

        #expect(closing == nil)
    }

    @Test("overdue event is 1 day after window end")
    func overdueEvent() {
        let todo = makeTodo(windowStart: "2026-06-01", windowEnd: "2026-06-10")
        let events = AttentionPolicy.events(for: todo)
        let overdue = events.first { $0.kind == .overdue }

        #expect(overdue != nil)
        #expect(overdue?.date.isoDateString == "2026-06-11")
        #expect(overdue?.priority == .urgent)
    }

    // MARK: - Status Filtering

    @Test("no events for done todos")
    func doneTodoNoEvents() {
        let todo = makeTodo(windowStart: "2026-06-01", windowEnd: "2026-06-10", status: .done)
        let events = AttentionPolicy.events(for: todo)
        #expect(events.isEmpty)
    }

    @Test("no events for deleted todos")
    func deletedTodoNoEvents() {
        let todo = makeTodo(windowStart: "2026-06-01", windowEnd: "2026-06-10", status: .deleted)
        let events = AttentionPolicy.events(for: todo)
        #expect(events.isEmpty)
    }

    // MARK: - allEvents

    @Test("allEvents combines and sorts by date across multiple todos")
    func allEventsSorted() {
        let todos = [
            makeTodo(id: "t1", windowStart: "2026-07-01", windowEnd: "2026-07-10"),
            makeTodo(id: "t2", windowStart: "2026-06-01", windowEnd: "2026-06-10")
        ]

        let events = AttentionPolicy.allEvents(todos: todos)
        #expect(!events.isEmpty)

        // Verify sorted by date
        for i in 1..<events.count {
            #expect(events[i].date >= events[i - 1].date)
        }

        // Both todo IDs present
        let todoIds = Set(events.map(\.todoId))
        #expect(todoIds.contains("t1"))
        #expect(todoIds.contains("t2"))
    }

    @Test("allEvents skips done and deleted todos")
    func allEventsFiltersByStatus() {
        let todos = [
            makeTodo(id: "t1", windowStart: "2026-06-01", windowEnd: "2026-06-10", status: .open),
            makeTodo(id: "t2", windowStart: "2026-06-01", windowEnd: "2026-06-10", status: .done),
            makeTodo(id: "t3", windowStart: "2026-06-01", windowEnd: "2026-06-10", status: .deleted)
        ]

        let events = AttentionPolicy.allEvents(todos: todos)
        let todoIds = Set(events.map(\.todoId))
        #expect(todoIds == ["t1"])
    }

    // MARK: - Edge Cases

    @Test("invalid date strings produce no events")
    func invalidDateStrings() {
        let todo = makeTodo(windowStart: "invalid", windowEnd: "also-invalid")
        let events = AttentionPolicy.events(for: todo)
        #expect(events.isEmpty)
    }

    @Test("single-day nudge is skipped (midDays = 0)")
    func singleDayWindowNudge() {
        // 1-day window (not same day — that's exact): start=1, end=2
        let todo = makeTodo(windowStart: "2026-06-01", windowEnd: "2026-06-02")
        let events = AttentionPolicy.events(for: todo)
        let nudge = events.first { $0.kind == .nudge }
        // 1-day window: midDays = 0, no nudge
        #expect(nudge == nil)
    }
}
