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
            window: TodoDetailsWindow(start: "2026-11-15", end: "2026-11-21", precision: .week, dueAt: nil)
        )
        #expect(rescheduled["window_start"] as? String == "2026-11-15")
        #expect(rescheduled["window_end"] as? String == "2026-11-21")
        #expect(rescheduled["precision"] as? String == "week")
        #expect(rescheduled["due_at"] is NSNull)

        let sameDay = TodoRepository.todoDetailsFields(
            title: "Same day",
            memo: nil,
            actorMemberId: "parent-1",
            window: TodoDetailsWindow(start: "2026-11-15", end: "2026-11-15", precision: .day, dueAt: nil)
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
                dueAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
        #expect(dueDay["due_at"] is Timestamp)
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
