import Foundation
import Testing
import FirebaseFirestore
@testable import Parentodo

/// M-ANCHOR seam S6: the anchor replay decodes subscriptions and computes the conflict scope through these statics,
/// so they must give the app's own results.
@Suite("Guide anchor conflict seam")
struct AnchorConflictSeamTests {
    private static var subscribedAt: Timestamp { Timestamp(seconds: 1_700_000_000, nanoseconds: 0) }
    private static var schoolAnchor: [String: Any] {
        [
            "kind": "school_entry_date",
            "date": "2031-03-01",
            "school_system": ["entry_month": 3, "entry_day": 1, "birth_year_offset": 7],
            "entry_year": 2031
        ]
    }

    private static func document(_ overrides: [String: Any] = [:]) -> [String: Any] {
        var data: [String: Any] = [
            "guide_id": "guide-1",
            "subject_kind": "member",
            "subject_member_id": "m1",
            "anchor_ref": ["owner_member_id": "m1", "kind": "school_entry_date"],
            "guide_version": 2,
            "subscribed_at": subscribedAt,
            "anchor": schoolAnchor
        ]
        data.merge(overrides) { _, new in new }
        return data
    }

    @Test("a subscription document decodes every field the app reads")
    func decodesDocument() throws {
        let subscription = try GuideSubscription(id: "guide-1__m1", firestoreData: Self.document([
            "updated_at": Timestamp(seconds: 1_700_000_100, nanoseconds: 123_600_000),
            "unsubscribed_at": Timestamp(seconds: 1_700_000_200, nanoseconds: 123_600_000),
            "pending_upgrade_to": 3,
            "approved_at": NSNull()
        ]))

        #expect(subscription.id == "guide-1__m1")
        #expect(subscription.guideId == "guide-1")
        #expect(subscription.subjectKind == .member)
        #expect(subscription.subjectMemberId == "m1")
        #expect(subscription.anchorRef == AnchorRef(ownerMemberId: "m1", kind: .schoolEntryDate))
        #expect(subscription.guideVersion == 2)
        #expect(subscription.startedAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(subscription.revisionDate == Date(timeIntervalSince1970: 1_700_000_100.124))
        #expect(subscription.unsubscribedAt == Timestamp(seconds: 1_700_000_200, nanoseconds: 123_600_000).dateValue())
        #expect(subscription.pendingUpgradeTo == 3)
        #expect(subscription.approvedAt == nil)
        #expect(subscription.anchor == GuideAnchor(
            kind: .schoolEntryDate,
            date: "2031-03-01",
            schoolSystem: SchoolSystem(entryMonth: 3, entryDay: 1, birthYearOffset: 7),
            entryYear: 2031
        ))
        #expect(subscription.anchorBackfill == nil)
    }

    @Test("a conflict subscription drops its stored anchor (ADR 0002)")
    func conflictDropsAnchor() throws {
        let subscription = try GuideSubscription(
            id: "guide-1__m1",
            firestoreData: Self.document(["anchor_backfill": "conflict"])
        )

        #expect(subscription.anchorBackfill == .conflict)
        #expect(subscription.anchor == nil)
    }

    @Test("an unknown backfill marker keeps the anchor and no conflict")
    func unknownBackfillKeepsAnchor() throws {
        let subscription = try GuideSubscription(
            id: "guide-1__m1",
            firestoreData: Self.document(["anchor_backfill": "done"])
        )

        #expect(subscription.anchorBackfill == nil)
        #expect(subscription.anchor?.date == "2031-03-01")
    }

    @Test("a malformed subscription document is refused", arguments: [
        ["guide_id": ""],
        ["subject_kind": "pet"],
        ["guide_version": 0],
        ["anchor_ref": ["member_id": "m1", "kind": "school_entry_date"]],
        ["subject_member_id": "m2"],
        ["subscribed_at": "2026-01-01"],
        ["updated_at": "2026-01-01"],
        ["pending_upgrade_to": "3"]
    ] as [[String: any Sendable]])
    func malformedIsRefused(overrides: [String: any Sendable]) {
        #expect(throws: (any Error).self) {
            try GuideSubscription(id: "guide-1__m1", firestoreData: Self.document(overrides.mapValues { $0 as Any }))
        }
    }

    @Test("the conflict scope holds every Todo of a conflict subscription, in input order")
    func conflictScope() {
        let subscriptions = [
            GuideSubscription(
                id: "s-conflict", guideId: "guide-1", subjectMemberId: "m1",
                anchorRef: AnchorRef(ownerMemberId: "m1", kind: .schoolEntryDate), guideVersion: 1,
                startedAt: Date(timeIntervalSince1970: 1_700_000_000), anchorBackfill: .conflict
            ),
            GuideSubscription(
                id: "s-clean", guideId: "guide-2", subjectMemberId: "m1",
                anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate), guideVersion: 1,
                startedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        ]
        let todos = [
            makeShiftTodo(id: "c2", sortOrder: 2, subscriptionId: "s-conflict"),
            makeShiftTodo(id: "clean", subscriptionId: "s-clean"),
            makeShiftTodo(id: "custom", guideId: nil),
            makeShiftTodo(id: "c1", sortOrder: 1, subscriptionId: "s-conflict"),
            makeShiftTodo(id: "orphan", subscriptionId: "s-missing")
        ]

        #expect(FamilyDataStore.anchorConflictTodoIds(in: todos, subscriptions: subscriptions) == ["c2", "c1"])
        #expect(FamilyDataStore.anchorConflictTodoIds(in: todos, subscriptions: []).isEmpty)
    }

    @Test("the store reads its conflict scope from the active Guides")
    @MainActor func storeUsesActiveGuides() {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let conflict = GuideSubscription(
            id: "s-conflict", guideId: "guide-1", subjectMemberId: "m1",
            anchorRef: AnchorRef(ownerMemberId: "m1", kind: .schoolEntryDate), guideVersion: 1,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000), anchorBackfill: .conflict
        )
        store.activeGuides = [
            GuideRecord(
                id: "guide-1", sourceGuideId: "guide-1", anchorType: .schoolEntryDate, guideVersion: 1,
                subscriptions: [conflict]
            )
        ]
        let todos = [
            makeShiftTodo(id: "c1", subscriptionId: "s-conflict"),
            makeShiftTodo(id: "custom", guideId: nil)
        ]

        #expect(store.anchorConflictTodoIds(in: todos) == ["c1"])
    }
}
