import Foundation
import Testing
@testable import Parentodo

/// Pins the Firestore wire shape of a pinned `ShiftIntent` for the shift transaction path.
/// `docs/data-model-decisions.md` §5.1 specifies `start`/`end`; `firestore.rules`
/// `validShiftIntent` (lines 185-192) requires `window_start`/`window_end`. This test pins the
/// documented client shape and rejects the rules shape, so the divergence stays visible.
@Suite("Schedule shift — pinned intent wire contract")
struct ScheduleShiftWireContractTests {
    @Test("pinned ShiftIntent round-trips through the transaction encoder and decoder")
    func pinnedShiftIntentRoundTripsThroughTransactionMapping() throws {
        let intent = ShiftIntent.pinned(start: "2026-04-10", end: "2026-04-12", precision: .period)

        let fields = TodoRepository.encodeShiftIntentForTransaction(intent)

        #expect(fields["kind"] as? String == "pinned")
        #expect(fields["start"] as? String == "2026-04-10")
        #expect(fields["end"] as? String == "2026-04-12")
        #expect(fields["precision"] as? String == Precision.period.rawValue)
        #expect(fields["window_start"] == nil, "rules shape diverges (firestore.rules:185-192); documented shape is start/end")
        #expect(fields["window_end"] == nil, "documented shape is start/end, not the firestore.rules shape")

        var document: [String: Any] = [
            "window_start": "2026-04-10",
            "window_end": "2026-04-12",
            "precision": Precision.period.rawValue,
            "status": TodoStatus.pending.rawValue,
            "title": "Pinned shift"
        ]
        document["shift_intent"] = fields

        let decoded = try #require(
            TodoRepository.todoFromTransactionData(id: "todo-pinned", data: document),
            "a pinned shift document written by the client must decode back"
        )
        guard case .pinned(let start, let end, let precision) = decoded.shiftIntent else {
            Issue.record("expected a pinned shift intent, got \(String(describing: decoded.shiftIntent))")
            return
        }
        #expect(start == "2026-04-10")
        #expect(end == "2026-04-12")
        #expect(precision == .period)
        #expect(decoded.windowStart == "2026-04-10")
        #expect(decoded.windowEnd == "2026-04-12")
    }
}
