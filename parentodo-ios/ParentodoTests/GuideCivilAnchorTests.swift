import Foundation
import Testing
@testable import Parentodo

/// ADR 0002: Guide anchors are civil dates stored on the subscription and the Member.
/// Run under several TZ values; every expectation is a civil day.
@Suite("Civil Guide anchors")
struct GuideCivilAnchorTests {
    private static let usSchool = SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6)

    private static func guide(_ id: String, anchorType: AnchorType, schoolSystem: SchoolSystem? = nil) -> Guide {
        Guide(
            id: id, anchorType: anchorType, schoolSystem: schoolSystem,
            title: id, subtitle: "", icon: "", items: []
        )
    }

    /// The Date a picker in the device time zone hands over for a civil day.
    private static func picked(_ civil: String, hour: Int = 8) throws -> Date {
        let parts = civil.split(separator: "-").compactMap { Int($0) }
        return try #require(ScheduleResolver.gregorianCalendar.date(
            from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: 30)
        ))
    }

    @Test("a school-entry anchor keeps the entry date and year the user chose")
    func schoolEntryAnchor() throws {
        let birth = try Self.picked("2025-03-10")
        let entry = ScheduleResolver.resolveAnchorDate(
            anchorType: .schoolEntryDate, birthDate: birth, isBorn: true,
            schoolSystem: Self.usSchool, schoolEntryYearOverride: 2032
        )
        let anchor = GuideAnchor(guide: Self.guide("us_ca_kindergarten_launch", anchorType: .schoolEntryDate, schoolSystem: Self.usSchool), anchorDate: entry)
        #expect(anchor == GuideAnchor(kind: .schoolEntryDate, date: "2032-09-01", schoolSystem: Self.usSchool, entryYear: 2032))
    }

    @Test("a birth-date anchor is the civil day the picker shows, with no school fields")
    func birthAnchor() throws {
        let anchor = GuideAnchor(guide: Self.guide("us_ca_baby_first_year", anchorType: .birthDate), anchorDate: try Self.picked("2025-03-11"))
        #expect(anchor == GuideAnchor(kind: .birthDate, date: "2025-03-11"))
    }

    @Test("the Firestore map round-trips and rejects malformed anchors")
    func firestoreMap() {
        let school = GuideAnchor(kind: .schoolEntryDate, date: "2031-09-01", schoolSystem: Self.usSchool, entryYear: 2031)
        let data = school.firestoreData
        #expect(data["kind"] as? String == "school_entry_date")
        #expect(data["date"] as? String == "2031-09-01")
        #expect(data["entry_year"] as? Int == 2031)
        #expect((data["school_system"] as? [String: Int]) == ["entry_month": 9, "entry_day": 1, "birth_year_offset": 6])
        #expect(GuideAnchor(firestoreData: data) == school)
        #expect(GuideAnchor(firestoreData: ["kind": "birth_date", "date": "2025-03-10"]) == GuideAnchor(kind: .birthDate, date: "2025-03-10"))
        #expect(GuideAnchor(firestoreData: ["kind": "birth_date", "date": "2025-02-30"]) == nil)
        #expect(GuideAnchor(firestoreData: ["kind": "school_entry_date", "date": "2031-09-01"]) == nil)
        #expect(GuideAnchor(firestoreData: nil) == nil)
    }

    @Test("a picked birth date stores its civil day and a UTC-noon Timestamp")
    func memberBirthDateFields() throws {
        let fields = MemberBirthDate.fields(pickedDate: try Self.picked("2025-03-11", hour: 0))
        #expect(fields.civilDate == "2025-03-11")
        #expect(CivilDatePolicy.format(fields.timestamp) == "2025-03-11")
        #expect(CivilDatePolicy.calendar.component(.hour, from: fields.timestamp) == 12)
        let local = try #require(MemberBirthDate.localDate(civilDate: "2025-03-11", timestamp: fields.timestamp))
        #expect(local.isoDateString == "2025-03-11")
    }

    @Test("shift anchors come from the civil birth date or the subscription anchor only")
    func anchorResolution() {
        let school = GuideSubscription(
            id: "us_ca_kindergarten_launch__child-1", guideId: "us_ca_kindergarten_launch",
            subjectMemberId: "child-1", anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .schoolEntryDate),
            guideVersion: 1, startedAt: Date(),
            anchor: GuideAnchor(kind: .schoolEntryDate, date: "2031-09-01", schoolSystem: Self.usSchool, entryYear: 2031)
        )
        #expect(GuideAnchorResolution.anchorDate(kind: .schoolEntryDate, birthCivilDate: "2025-03-10", subscription: school)
            == CivilDatePolicy.parse("2031-09-01"))
        #expect(GuideAnchorResolution.anchorDate(kind: .birthDate, birthCivilDate: "2025-03-10", subscription: school)
            == CivilDatePolicy.parse("2025-03-10"))
        #expect(GuideAnchorResolution.anchorDate(kind: .birthDate, birthCivilDate: nil, subscription: nil) == nil)
        let legacy = GuideSubscription(
            id: school.id, guideId: school.guideId, subjectMemberId: "child-1",
            anchorRef: school.anchorRef, guideVersion: 1, startedAt: Date()
        )
        #expect(GuideAnchorResolution.anchorDate(kind: .schoolEntryDate, birthCivilDate: "2025-03-10", subscription: legacy) == nil)
    }

    @Test("F12: shifting a US kindergarten Todo by a day stays in January 2031")
    func kindergartenShift() throws {
        let rule = ScheduleRule(distance: DateComponents(month: -8), windowDuration: .components(DateComponents(month: 1)))
        let subscription = GuideSubscription(
            id: "us_ca_kindergarten_launch__child-1", guideId: "us_ca_kindergarten_launch",
            subjectMemberId: "child-1", anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .schoolEntryDate),
            guideVersion: 1, startedAt: Date(),
            anchor: GuideAnchor(kind: .schoolEntryDate, date: "2031-09-01", schoolSystem: Self.usSchool, entryYear: 2031)
        )
        let todo = Todo(
            id: "\(subscription.id)__us_ca_kg_01", guideId: subscription.guideId,
            sourceGuideItemId: "us_ca_kg_01", subscriptionId: subscription.id, title: "Kindergarten",
            anchorRef: subscription.anchorRef, scheduleRule: rule, sortOrder: 1,
            windowStart: "2031-01-01", windowEnd: "2031-01-31", precision: .month, dueAt: nil,
            memo: nil, status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
        let anchor = try #require(GuideAnchorResolution.anchorDate(
            kind: .schoolEntryDate, birthCivilDate: "2025-03-10", subscription: subscription
        ))
        let shifted = try ScheduleShiftService.shiftWithChain(
            target: todo, allTodos: [todo], offset: DateComponents(day: 1),
            anchorDates: [todo.id: anchor], today: "2026-11-15"
        )
        #expect(shifted.first?.windowStart == "2031-01-02")
        #expect(shifted.first?.windowEnd == "2031-02-01")
    }
}
