import Foundation
import Testing
@testable import Parentodo

/// The S2 equivalence harness: `GuideService.preview` must compute what the old
/// `GuideDetailView` computed for the same inputs, and follow the store's injected calendar.
@Suite("GuideService preview")
@MainActor
struct GuideServiceComparisonTests {

    @Test("preview count, items, anchor and eligibility match the old detail view")
    func previewMatchesLegacyDetailView() throws {
        let child = GuideServiceFixtures.child("child-1", birthDate: GuideServiceFixtures.now)
        let assigned = GuideServiceFixtures.child("child-assigned", birthDate: GuideServiceFixtures.now)
        let guide = GuideServiceFixtures.guide()
        let record = GuideServiceFixtures.record(id: "record-1", sourceGuideId: guide.id, memberIds: [assigned.id])
        let store = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child, assigned],
            guides: [guide],
            activeGuides: [record]
        )

        let service = try #require(store.guides)
        let preview = try #require(service.preview(
            guideId: guide.id,
            childId: child.id,
            entryYearAdjust: 1,
            pickedBirthDate: nil
        ))
        let legacy = legacyDetail(
            store: store,
            guide: guide,
            child: child,
            deviceCalendar: .current,
            entryYearAdjust: 1,
            pickedBirthDate: nil
        )

        #expect(preview.anchorDate == legacy.anchorDate)
        #expect(preview.futureItemCount == legacy.futureItemCount)
        #expect(preview.items.map(\.item.id) == guide.orderedItems.map(\.id))
        #expect(preview.canSave == (legacy.anchorDate != nil && legacy.futureItemCount > 0))
        #expect(service.eligibleChildren(guideId: guide.id).map(\.id) == legacy.availableChildIds)
        #expect(!legacy.availableChildIds.contains(assigned.id))
    }

    @Test("a child with no birth date is not ready until the picked date is confirmed")
    func previewWaitsForThePickedBirthDate() throws {
        let child = GuideServiceFixtures.child("child-undated", birthDate: nil)
        let guide = GuideServiceFixtures.guide(
            anchorType: .schoolEntryDate, schoolSystem: .koreanElementary
        )
        let store = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child], guides: [guide]
        )
        let service = try #require(store.guides)

        let open = try #require(service.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))
        let confirmed = try #require(service.preview(
            guideId: guide.id, childId: child.id,
            entryYearAdjust: 0, pickedBirthDate: GuideServiceFixtures.now
        ))

        #expect(!open.anchorIsReady)
        #expect(open.items.isEmpty)
        #expect(!open.canSave)
        #expect(confirmed.anchorIsReady)
        #expect(!confirmed.items.isEmpty)
        #expect(confirmed.canSave)
    }

    @Test("the entry-year anchor follows each store's injected calendar")
    func anchorYearFollowsInjectedCalendar() throws {
        let tokyo = GuideServiceFixtures.calendar(in: "Asia/Tokyo")
        let losAngeles = GuideServiceFixtures.calendar(in: "America/Los_Angeles")
        let birthInstant = GuideServiceFixtures.instant(year: 2014, month: 1, day: 1, hour: 4, timeZone: .gmt)
        let child = GuideServiceFixtures.child("child-1", birthDate: birthInstant)
        let system = SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6)
        let guide = GuideServiceFixtures.guide(anchorType: .schoolEntryDate, schoolSystem: system)
        let tokyoStore = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child], guides: [guide], calendar: { tokyo }
        )
        let laStore = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child], guides: [guide], calendar: { losAngeles }
        )

        let tokyoPreview = try #require(tokyoStore.guides?.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))
        let laPreview = try #require(laStore.guides?.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))
        let tokyoLegacy = legacyDetail(
            store: tokyoStore, guide: guide, child: child, deviceCalendar: tokyo,
            entryYearAdjust: 0, pickedBirthDate: nil
        )
        let laLegacy = legacyDetail(
            store: laStore, guide: guide, child: child, deviceCalendar: losAngeles,
            entryYearAdjust: 0, pickedBirthDate: nil
        )

        let tokyoAnchor = try #require(tokyoPreview.anchorDate)
        let laAnchor = try #require(laPreview.anchorDate)
        #expect(tokyoAnchor == tokyoLegacy.anchorDate)
        #expect(laAnchor == laLegacy.anchorDate)
        #expect(tokyoAnchor != laAnchor)
        #expect(Calendar.gregorian(matching: tokyo).component(.year, from: tokyoAnchor) == 2020)
        #expect(Calendar.gregorian(matching: losAngeles).component(.year, from: laAnchor) == 2019)
    }

    @Test("each store resolves windows in its injected time zone")
    func windowFollowsInjectedTimeZone() throws {
        let tokyo = GuideServiceFixtures.calendar(in: "Asia/Tokyo")
        let losAngeles = GuideServiceFixtures.calendar(in: "America/Los_Angeles")
        let birthInstant = GuideServiceFixtures.instant(year: 2014, month: 1, day: 1, hour: 4, timeZone: .gmt)
        let child = GuideServiceFixtures.child("child-1", birthDate: birthInstant)
        let guide = GuideServiceFixtures.guide(items: [
            GuideServiceFixtures.item(id: "next-day", startDay: 1, lengthDays: 0, sortOrder: 1)
        ])
        let tokyoStore = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child], guides: [guide], calendar: { tokyo }
        )
        let laStore = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child], guides: [guide], calendar: { losAngeles }
        )

        let tokyoPreview = try #require(tokyoStore.guides?.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))
        let laPreview = try #require(laStore.guides?.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))

        #expect(tokyoPreview.items.first?.window.windowStart == "2014-01-02")
        #expect(laPreview.items.first?.window.windowStart == "2014-01-01")
    }

    @Test("the entry-year adjustment moves the school-entry anchor like the old computation")
    func entryYearAdjustmentMatchesLegacy() throws {
        let child = GuideServiceFixtures.child(
            "child-1",
            birthDate: GuideServiceFixtures.instant(year: 2015, month: 5, day: 4, hour: 12, timeZone: .gmt)
        )
        let guide = GuideServiceFixtures.guide(anchorType: .schoolEntryDate, schoolSystem: .koreanElementary)
        let store = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child], guides: [guide]
        )
        let service = try #require(store.guides)

        var anchors: [Date] = []
        for adjustment in [-1, 0, 1] {
            let preview = try #require(service.preview(
                guideId: guide.id, childId: child.id,
                entryYearAdjust: adjustment, pickedBirthDate: nil
            ))
            let legacy = legacyDetail(
                store: store, guide: guide, child: child, deviceCalendar: .current,
                entryYearAdjust: adjustment, pickedBirthDate: nil
            )
            #expect(preview.anchorDate == legacy.anchorDate)
            anchors.append(try #require(preview.anchorDate))
        }
        #expect(anchors[0] != anchors[1])
        #expect(anchors[1] != anchors[2])
    }

    @Test("preview sorts items by sortOrder")
    func previewSortsItems() throws {
        let child = GuideServiceFixtures.child("child-1", birthDate: GuideServiceFixtures.now)
        let guide = GuideServiceFixtures.guide(items: [
            GuideServiceFixtures.item(id: "second", startDay: 3, lengthDays: 1, sortOrder: 2),
            GuideServiceFixtures.item(id: "first", startDay: 1, lengthDays: 1, sortOrder: 1),
        ])
        let store = GuideServiceFixtures.makeStore(
            members: [GuideServiceFixtures.parent(), child], guides: [guide]
        )

        let preview = try #require(store.guides?.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))

        #expect(preview.items.map(\.item.id) == ["first", "second"])
    }

    // MARK: - Legacy detail view, transcribed

    private struct LegacyDetail {
        let availableChildIds: [String]
        let anchorDate: Date?
        let futureItemCount: Int
    }

    /// The old `GuideDetailView` computation, with the device calendar and zone explicit.
    private func legacyDetail(
        store: FamilyDataStore,
        guide: Guide,
        child: FamilyMemberInfo,
        deviceCalendar: Calendar,
        entryYearAdjust: Int,
        pickedBirthDate: Date?
    ) -> LegacyDetail {
        let assigned = Set(
            store.activeGuides
                .filter { $0.sourceGuideId == guide.id }
                .flatMap(\.guideSubscriptions)
                .filter(\.isActive)
                .compactMap(\.subjectMemberId)
        )
        let available = store.childMembers.filter { !assigned.contains($0.id) }.map(\.id)
        let isSchool = guide.anchorType == .schoolEntryDate
        let birthDate = child.birthDate ?? pickedBirthDate
        let baseEntryYear: Int? = {
            guard isSchool, let birthDate else { return nil }
            let birthYear = Calendar.gregorian(matching: deviceCalendar).component(.year, from: birthDate)
            return birthYear + (guide.schoolSystem?.birthYearOffset ?? 6)
        }()
        let adjustedEntryYear = baseEntryYear.map { $0 + entryYearAdjust }
        let anchorDate: Date? = {
            guard let birthDate else { return nil }
            return ScheduleResolver.resolveAnchorDate(
                anchorType: guide.anchorType,
                birthDate: birthDate,
                isBorn: child.isBorn,
                schoolSystem: guide.schoolSystem,
                schoolEntryYearOverride: isSchool ? adjustedEntryYear : nil
            )
        }()
        let today = store.clock().isoDateString(in: deviceCalendar.timeZone)
        let futureItemCount: Int = {
            guard let anchorDate else { return 0 }
            return guide.items
                .map {
                    ScheduleResolver.resolve(
                        anchor: anchorDate, rule: $0.scheduleRule, timeZone: deviceCalendar.timeZone
                    )
                }
                .count { !GuideCreationItems.hasEnded($0, today: today) }
        }()
        return LegacyDetail(
            availableChildIds: available,
            anchorDate: anchorDate,
            futureItemCount: futureItemCount
        )
    }
}
