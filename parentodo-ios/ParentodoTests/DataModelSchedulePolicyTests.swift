import Foundation
import Testing
@testable import Parentodo

@Suite("Schedule policy")
struct DataModelSchedulePolicyTests {
    @Test("Civil-date policy rejects malformed values and preserves leap-day boundaries")
    func civilDatePolicyIsStrict() {
        #expect(CivilDatePolicy.isCanonical("2024-02-29"))
        #expect(!CivilDatePolicy.isCanonical("2023-02-29"))
        #expect(!CivilDatePolicy.isCanonical("2024-2-09"))
        #expect(!CivilDatePolicy.isCanonical("2024-02-09T00:00:00Z"))
        let leap = CivilDatePolicy.parse("2024-02-29")
        #expect(leap.map(CivilDatePolicy.format) == "2024-02-29")
    }

    @Test("Pinned intent rejects canonical and legacy window disagreement")
    func pinnedIntentRejectsCanonicalLegacyMismatch() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "kind": "pinned",
            "start": "2026-01-01",
            "windowStart": "2026-01-02",
            "end": "2026-01-03",
            "precision": "day"
        ])
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(ShiftIntent.self, from: data)
        }
    }

    @Test("AnchorRef preserves owner-member semantics")
    func anchorRefUsesOwnerMember() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "ownerMemberId": "parent-1",
            "memberId": "child-1",
            "kind": "birth_date"
        ])
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(AnchorRef.self, from: data)
        }
        let ref = AnchorRef(ownerMemberId: "parent-1", kind: .birthDate)
        #expect(ref.memberId == "parent-1")
    }

    @Test("DateComponents clamps month and year boundaries in one calendar operation")
    func dateComponentsClampMonthAndYearBoundaries() throws {
        let startComponents = DateComponents(year: 2024, month: 1, day: 31, hour: 12)
        let start = try #require(CivilDatePolicy.calendar.date(from: startComponents))
        let shifted = try #require(DateComponents(month: 1).applyingAsSingleTodoOffset(to: start))
        #expect(CivilDatePolicy.format(shifted) == "2024-02-29")
        let leapComponents = DateComponents(year: 2024, month: 2, day: 29, hour: 12)
        let leapEnd = try #require(CivilDatePolicy.calendar.date(from: leapComponents))
        let nextYear = try #require(DateComponents(year: 1).applyingAsSingleTodoOffset(to: leapEnd))
        #expect(CivilDatePolicy.format(nextYear) == "2025-02-28")
    }
}
