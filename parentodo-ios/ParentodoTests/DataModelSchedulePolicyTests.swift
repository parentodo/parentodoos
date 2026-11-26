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

    @Test("Pinned intent decodes canonical fields and ignores unknown fields")
    func pinnedIntentUsesCanonicalFields() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "kind": "pinned",
            "start": "2026-01-01",
            "windowStart": "2026-01-02",
            "end": "2026-01-03",
            "precision": "day"
        ])
        let intent = try JSONDecoder().decode(ShiftIntent.self, from: data)
        #expect(intent == .pinned(start: "2026-01-01", end: "2026-01-03", precision: .day))
    }

    @Test("AnchorRef decodes canonical owner field and ignores unknown fields")
    func anchorRefUsesOwnerMember() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "ownerMemberId": "parent-1",
            "memberId": "child-1",
            "kind": "birth_date"
        ])
        let ref = try JSONDecoder().decode(AnchorRef.self, from: data)
        #expect(ref.ownerMemberId == "parent-1")
        #expect(ref.kind == .birthDate)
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

    // Foundation on iOS 26.3.1 and macOS 26.7.3 adds -24 months to 2024-02-29 as 2022-03-01, -48 as 2020-02-28, and
    // gets other negative moves into February from days 29-31 wrong too (2024-01-31 - 23 months = 2022-03-01).
    @Test("A month move from Feb 29 clamps to the target month's last day (SR-014)", arguments: [
        ("2024-02-29", -24, "2022-02-28"),
        ("2024-02-29", -48, "2020-02-29"),
        ("2028-02-29", -24, "2026-02-28"),
        ("2000-02-29", -48, "1996-02-29"),
        ("2024-02-29", -12, "2023-02-28"),
        ("2024-02-29", 24, "2026-02-28"),
        ("2024-02-29", 48, "2028-02-29"),
        ("2024-01-31", -23, "2022-02-28"),
        ("2024-03-31", -25, "2022-02-28"),
    ])
    func monthMoveFromLeapDayClampsOnce(_ start: String, _ months: Int, _ expected: String) throws {
        let offset = DateComponents(month: months)
        let civil = try #require(CivilDatePolicy.parse(start))
        let shifted = try #require(offset.applyingAsSingleTodoOffset(to: civil))
        #expect(CivilDatePolicy.format(shifted) == expected)
        #expect(try ScheduleShiftService.addOffset(offset, to: start) == expected)
        let local = try #require(Date.fromISODateString(start))
        let stepped = try #require(offset.applyingAsSingleTodoOffset(to: local, calendar: ScheduleResolver.gregorianCalendar))
        #expect(stepped.isoDateString == expected)
    }
}
