import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

/// ADR 0002 persistence: the civil anchor reaches the subscription document and the Member document,
/// and the shift path reads it back. Needs Firebase and FamilyDataStore, so it runs on the simulator only.
@Suite("Civil Guide anchor persistence")
struct GuideCivilAnchorPersistenceTests {
    private static let usSchool = SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6)
    private static let schoolAnchor = GuideAnchor(
        kind: .schoolEntryDate, date: "2032-09-01", schoolSystem: usSchool, entryYear: 2032
    )

    private static func guide() -> Guide {
        Guide(
            id: "us_ca_kindergarten_launch", anchorType: .schoolEntryDate, schoolSystem: usSchool,
            title: "Kindergarten", subtitle: "", icon: "",
            items: [GuideItem(
                id: "us_ca_kg_01", title: "Kindergarten",
                scheduleRule: ScheduleRule(distance: DateComponents(month: -8), windowDuration: .components(DateComponents(month: 1))),
                sortOrder: 1,
                taskType: nil
            )]
        )
    }

    @Test("a Guide create payload carries the civil anchor and its operation data round-trips it")
    @MainActor func payloadCarriesAnchor() throws {
        let entry = try #require(ScheduleResolver.gregorianCalendar.date(from: DateComponents(year: 2032, month: 9, day: 1)))
        let payload = try TodoRepository().guideCreatePayload(guide: Self.guide(), memberId: "child-1", anchorDate: entry)
        #expect(payload.anchor == Self.schoolAnchor)
        let data = TodoMutationOperationGuideCodec.data(from: payload)
        #expect(TodoMutationOperationGuideCodec.decodePayload(from: data)?.anchor == Self.schoolAnchor)
        var legacy = data
        legacy.removeValue(forKey: "anchor")
        #expect(TodoMutationOperationGuideCodec.decodePayload(from: legacy)?.anchor == nil)
    }

    @Test("the subscription document stores the anchor map")
    @MainActor func subscriptionDocumentStoresAnchor() throws {
        let entry = try #require(ScheduleResolver.gregorianCalendar.date(from: DateComponents(year: 2032, month: 9, day: 1)))
        let payload = try TodoRepository().guideCreatePayload(guide: Self.guide(), memberId: "child-1", anchorDate: entry)
        let data = TodoRepository.guideSubscriptionData(payload)
        let anchor = try #require(data["anchor"] as? [String: Any])
        #expect(GuideAnchor(firestoreData: anchor) == Self.schoolAnchor)
    }

    @Test("a birth-date correction writes the civil day and a UTC-noon Timestamp")
    @MainActor func birthDateUpdate() throws {
        let picked = try #require(ScheduleResolver.gregorianCalendar.date(
            from: DateComponents(year: 2025, month: 3, day: 11, hour: 8, minute: 30)
        ))
        let data = FamilyRepository.memberBirthDateUpdate(birthDate: picked, anchors: [], memberId: "child-1")
        #expect(data["birth_civil_date"] as? String == "2025-03-11")
        let timestamp = try #require((data["birth_date"] as? Timestamp)?.dateValue())
        #expect(timestamp == CivilDatePolicy.parse("2025-03-11"))
    }

    @Test("shift anchors come from the subscription anchor and the civil birth date")
    @MainActor func storeAnchors() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let school = GuideSubscription(
            id: "us_ca_kindergarten_launch__child-1", guideId: "us_ca_kindergarten_launch",
            subjectMemberId: "child-1", anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .schoolEntryDate),
            guideVersion: 1, startedAt: Date(), anchor: Self.schoolAnchor
        )
        store.activeGuides = [GuideRecord(
            id: school.guideId, sourceGuideId: school.guideId, anchorType: .schoolEntryDate, subscriptions: [school]
        )]
        store.members = [
            FamilyMemberInfo(
                id: "child-1", name: "Child", role: MemberRole.child.rawValue, gender: "Boy", isBorn: true,
                birthDate: Date.fromISODateString("2025-03-10"), birthCivilDate: "2025-03-10"
            ),
            FamilyMemberInfo(
                id: "child-2", name: "Legacy", role: MemberRole.child.rawValue, gender: "Girl", isBorn: true,
                birthDate: Date.fromISODateString("2025-03-10")
            ),
        ]
        func todo(_ id: String, _ member: String, _ kind: AnchorKind, subscription: String) -> Todo {
            Todo(
                id: id, guideId: "g", subscriptionId: subscription, title: id,
                anchorRef: AnchorRef(ownerMemberId: member, kind: kind),
                scheduleRule: ScheduleRule(distance: DateComponents(month: 1)), sortOrder: 0,
                windowStart: "2031-01-01", windowEnd: "2031-01-01", precision: .day, dueAt: nil,
                memo: nil, status: .pending, completedAt: nil, taskType: nil, createdAt: nil
            )
        }
        let anchors = store.scheduleAnchorDates(for: [
            todo("school", "child-1", .schoolEntryDate, subscription: school.id),
            todo("birth", "child-1", .birthDate, subscription: "us_ca_baby_first_year__child-1"),
            todo("legacy-birth", "child-2", .birthDate, subscription: "us_ca_baby_first_year__child-2"),
        ])
        #expect(anchors == [
            "school": CivilDatePolicy.parse("2032-09-01")!,
            "birth": CivilDatePolicy.parse("2025-03-10")!,
        ])
    }
}
