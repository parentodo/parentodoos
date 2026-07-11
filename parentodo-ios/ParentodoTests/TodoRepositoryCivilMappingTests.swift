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

    @Test("anchor decoding requires canonical owner field and rejects aliases")
    @MainActor func canonicalOwnerFieldOnly() {
        let repo = TodoRepository()
        let canonical = repo.decodeAnchorRef(["owner_member_id": "child-1", "kind": "birth_date"])
        let legacy = repo.decodeAnchorRef(["member_id": "child-1", "kind": "birth_date"])
        let mixed = repo.decodeAnchorRef([
            "owner_member_id": "child-1", "member_id": "child-1", "kind": "birth_date"
        ])
        let encoded = repo.encodeAnchorRef(AnchorRef(ownerMemberId: "child-1", kind: .birthDate))

        #expect(canonical == AnchorRef(ownerMemberId: "child-1", kind: .birthDate))
        #expect(legacy == nil)
        #expect(mixed == nil)
        #expect(encoded["owner_member_id"] as? String == "child-1")
        #expect(encoded["member_id"] == nil)
    }

    @Test("pinned intent rejects legacy timestamp windows")
    @MainActor func legacyTimestampWindowsAreRejected() throws {
        let repo = TodoRepository()
        let startDate = try #require(Date.fromISODateString("2026-05-01"))
        let endDate = try #require(Date.fromISODateString("2026-05-03"))

        #expect(repo.decodeShiftIntent([
            "kind": "pinned",
            "window_start": Timestamp(date: startDate),
            "window_end": Timestamp(date: endDate),
            "precision": Precision.week.rawValue
        ]) == nil)
    }

    @Test("top-level windows reject malformed, impossible, and reversed civil dates")
    @MainActor func invalidTopLevelWindowsAreRejected() {
        let repo = TodoRepository()
        for (start, end) in [
            ("2026-5-01", "2026-05-03"),
            ("2026-02-30", "2026-03-01"),
            ("2025-02-29", "2025-03-01"),
            ("2026-05-03", "2026-05-01")
        ] {
            var data = todoData()
            data["window_start"] = start
            data["window_end"] = end
            #expect(repo.todoFromData(id: "invalid-\(start)-\(end)", data: data) == nil)
        }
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
