import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Todo edit payload")
struct TodoEditPayloadTests {
    @Test("writes only the rules-allowed field set")
    func allowedFieldSet() {
        let fields = TodoRepository.todoDetailsFields(
            title: "Edited",
            memo: "Note",
            actorMemberId: "parent-1"
        )
        #expect(Set(fields.keys) == Set(["title", "memo", "updated_at", "updated_by"]))
        #expect(fields["title"] as? String == "Edited")
        #expect(fields["memo"] as? String == "Note")
        #expect(fields["updated_by"] as? String == "parent-1")
        #expect(fields["updated_at"] is FieldValue)
    }

    @Test("carries the window and clears a stale due time")
    func windowFields() {
        let rescheduled = TodoRepository.todoDetailsFields(
            title: "Moved",
            memo: nil,
            actorMemberId: "parent-1",
            window: TodoDetailsWindow(
                start: "2026-11-15", end: "2026-11-21", precision: .week, dueAt: nil, today: "2026-11-15"
            )
        )
        #expect(rescheduled["window_start"] as? String == "2026-11-15")
        #expect(rescheduled["window_end"] as? String == "2026-11-21")
        #expect(rescheduled["precision"] as? String == "week")
        #expect(rescheduled["due_at"] is NSNull)

        let sameDay = TodoRepository.todoDetailsFields(
            title: "Same day",
            memo: nil,
            actorMemberId: "parent-1",
            window: TodoDetailsWindow(
                start: "2026-11-15", end: "2026-11-15", precision: .day, dueAt: nil, today: "2026-11-15"
            )
        )
        #expect(sameDay["due_at"] is NSNull)

        let dueDay = TodoRepository.todoDetailsFields(
            title: "Due day",
            memo: nil,
            actorMemberId: "parent-1",
            window: TodoDetailsWindow(
                start: "2026-11-15",
                end: "2026-11-15",
                precision: .day,
                dueAt: Date(timeIntervalSince1970: 1_700_000_000),
                today: "2026-11-15"
            )
        )
        #expect(dueDay["due_at"] is Timestamp)
    }

    @Test("refuses a changed window that ends before today (SR-074)")
    func changedPastWindowIsRefused() {
        let stored: [String: Any] = [
            "window_start": "2026-11-22", "window_end": "2026-11-28", "precision": "week"
        ]
        let past = TodoDetailsWindow(
            start: "2026-11-01", end: "2026-11-10", precision: .monthPortion, dueAt: nil, today: "2026-11-20"
        )
        let endsToday = TodoDetailsWindow(
            start: "2026-11-20", end: "2026-11-20", precision: .day, dueAt: nil, today: "2026-11-20"
        )

        #expect(TodoRepository.refusesPastWindow(past, stored: stored))
        #expect(TodoRepository.refusesPastWindow(endsToday, stored: stored) == false)
        #expect(TodoRepository.refusesPastWindow(nil, stored: stored) == false)
    }

    @Test("keeps an unchanged overdue window, so a title edit still saves")
    func unchangedOverdueWindowIsKept() {
        let stored: [String: Any] = [
            "window_start": "2026-11-01", "window_end": "2026-11-10", "precision": "monthPortion"
        ]
        let same = TodoDetailsWindow(
            start: "2026-11-01", end: "2026-11-10", precision: .monthPortion, dueAt: nil, today: "2026-11-20"
        )

        #expect(TodoRepository.refusesPastWindow(same, stored: stored) == false)
    }

    @Test("maps the refusal to the schedule-in-past error")
    func refusalMapsToScheduleInPast() {
        let error = TodoRepository.clientLifecycleError(
            TodoClientLifecycleTransactionError.windowEndsBeforeToday as NSError,
            target: .archive
        )
        #expect(error as? TodoLifecycleAPIError == .scheduleInPast)
    }

    @Test("clears the memo with null")
    func clearedMemoIsNull() {
        let fields = TodoRepository.todoDetailsFields(
            title: "Edited",
            memo: nil,
            actorMemberId: "parent-1"
        )
        #expect(fields["memo"] is NSNull)
    }
}
