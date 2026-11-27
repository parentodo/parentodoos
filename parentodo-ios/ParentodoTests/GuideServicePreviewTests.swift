import Foundation
import Testing
@testable import Parentodo

/// S2: GuideService.preview against the GuideDetailView calculation it replaced, fed the store's calendar and clock.
@Suite("GuideService preview") @MainActor
struct GuideServicePreviewTests {
    private typealias Fixtures = GuideServiceFixtures
    private typealias Reference = GuideLogicReference

    private static let now = Fixtures.instant("2026-11-27T03:00:00Z")
    /// Kiritimati (UTC+14) and Adak (UTC-10) put these instants in different Gregorian years.
    private static let yearBoundaryBirth = Fixtures.instant("2019-12-31T12:00:00Z")
    private static let yearBoundaryPick = Fixtures.instant("2020-12-31T20:00:00Z")

    private static let calendars = [
        Fixtures.calendar(.gregorian, timeZone: "Pacific/Kiritimati"),
        Fixtures.calendar(.gregorian, timeZone: "America/Adak"),
        Fixtures.calendar(.buddhist, timeZone: "Pacific/Kiritimati"),
        Fixtures.calendar(.japanese, timeZone: "America/Adak")
    ]

    private static let children = [
        Fixtures.child("born-boundary", birthDate: yearBoundaryBirth),
        Fixtures.child("born-2013", birthDate: Fixtures.instant("2013-05-04T00:00:00Z")),
        Fixtures.child("unborn", isBorn: false, birthDate: Fixtures.instant("2027-03-01T00:00:00Z")),
        Fixtures.child("born-undated", birthDate: nil),
        Fixtures.child("unborn-undated", isBorn: false, birthDate: nil)
    ]

    private static var guides: [Guide] {
        GuideLoader.loadAllUnfiltered() + [
            Fixtures.guide("school-no-system", anchorType: .schoolEntryDate),
            Fixtures.guide("school-kr", anchorType: .schoolEntryDate, schoolSystem: .koreanElementary),
            Fixtures.guide("wedding", anchorType: .weddingDate),
            Fixtures.guide("due", anchorType: .dueDate)
        ]
    }

    @Test("the grid covers every anchor type")
    func gridCoversEveryAnchorType() {
        let types = Set(Self.guides.map(\.anchorType.rawValue))
        #expect(types == ["birth_date", "due_date", "school_entry_date", "wedding_date"])
        #expect(Self.guides.contains { $0.anchorType == .schoolEntryDate && $0.schoolSystem == nil })
    }

    @Test("preview equals the GuideDetailView calculation for every calendar, Guide, child, picked date and adjustment")
    func previewMatchesGuideDetailView() throws {
        var compared = 0
        for calendar in Self.calendars {
            let store = Fixtures.store(now: Self.now, calendar: calendar)
            store.availableGuides = Self.guides
            store.members = Self.children
            let service = try #require(store.guides)
            for guide in Self.guides {
                for child in Self.children {
                    for pick in [nil, Self.yearBoundaryPick] {
                        for adjust in -1...1 {
                            let state = Reference.DetailState(
                                guide: guide, selectedChild: child, showDatePicker: pick == nil,
                                pickedDate: pick ?? Self.now, entryYearAdjust: adjust
                            )
                            let preview = try #require(service.preview(
                                guideId: guide.id, childId: child.id, entryYearAdjust: adjust, pickedBirthDate: pick
                            ))
                            expect(preview, matches: state, deviceCalendar: calendar)
                            let selection = GuideChildSelectionState(
                                selectedChild: child, showDatePicker: state.showDatePicker,
                                entryYearAdjust: adjust, pickedDate: state.pickedDate
                            )
                            let sheetPreview = try #require(service.preview(guideId: guide.id, selection: selection))
                            expect(sheetPreview, matches: state, deviceCalendar: calendar)
                            #expect(selection.showsBirthDatePicker == Reference.showsBirthDatePicker(state))
                            compared += 1
                        }
                    }
                }
            }
        }
        #expect(compared == Self.calendars.count * Self.guides.count * Self.children.count * 2 * 3)
    }

    private func expect(_ preview: GuidePreview, matches state: Reference.DetailState, deviceCalendar: Calendar) {
        let label = "\(state.guide.id) \(state.selectedChild?.id ?? "-") \(deviceCalendar.identifier) "
            + "\(deviceCalendar.timeZone.identifier) picker=\(state.showDatePicker) adjust=\(state.entryYearAdjust)"
        let items = Reference.resolvedItems(state, deviceCalendar: deviceCalendar, now: Self.now)
        #expect(preview.anchorDate == Reference.resolvedAnchorDate(state, deviceCalendar: deviceCalendar), "\(label)")
        #expect(preview.entryYear == Reference.adjustedEntryYear(state, deviceCalendar: deviceCalendar), "\(label)")
        #expect(preview.items.map(\.item.id) == items.map(\.item.id), "\(label)")
        #expect(preview.items.map(\.window) == items.map(\.window), "\(label)")
        #expect(preview.items.map(\.isPast) == items.map(\.isPast), "\(label)")
        #expect(
            preview.remainingCount == Reference.futureItemCount(state, deviceCalendar: deviceCalendar, now: Self.now),
            "\(label)"
        )
        #expect(
            preview.canSave
                == Reference.isSaveEnabled(state, isSaving: false, deviceCalendar: deviceCalendar, now: Self.now),
            "\(label)"
        )
        #expect(preview.isAnchorReady == Reference.anchorIsReady(state), "\(label)")
        #expect(preview.latestBirthDate == Self.now, "\(label)")
    }

    @Test("the grid reaches past and remaining items, and both school entry years of the boundary birth")
    func gridIsNotVacuous() throws {
        var pastSeen = false
        var remainingSeen = false
        var boundaryYears: Set<Int> = []
        for calendar in Self.calendars {
            let store = Fixtures.store(now: Self.now, calendar: calendar)
            store.availableGuides = Self.guides
            store.members = Self.children
            let service = try #require(store.guides)
            for guide in Self.guides {
                let preview = service.preview(
                    guideId: guide.id, childId: "born-boundary", entryYearAdjust: 0, pickedBirthDate: nil
                )
                pastSeen = pastSeen || (preview?.items.contains(where: \.isPast) ?? false)
                remainingSeen = remainingSeen || (preview?.remainingCount ?? 0) > 0
                if guide.id == "school-no-system", let year = preview?.entryYear { boundaryYears.insert(year) }
            }
        }
        #expect(pastSeen)
        #expect(remainingSeen)
        #expect(boundaryYears == [2025, 2026])
    }

    @Test("the school entry year follows the store calendar, not the device calendar")
    func entryYearFollowsStoreCalendar() throws {
        let device = Fixtures.calendar(.gregorian, timeZone: "America/Adak")
        let storeCalendar = Fixtures.calendar(.gregorian, timeZone: "Pacific/Kiritimati")
        let guide = Fixtures.guide("school-kr", anchorType: .schoolEntryDate, schoolSystem: .koreanElementary)
        let child = Fixtures.child("born-boundary", birthDate: Self.yearBoundaryBirth)
        let store = Fixtures.store(now: Self.now, calendar: storeCalendar)
        store.availableGuides = [guide]
        store.members = [child]
        let state = Reference.DetailState(
            guide: guide, selectedChild: child, showDatePicker: false, pickedDate: Self.now, entryYearAdjust: 0
        )

        let preview = try #require(store.guides?.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))

        #expect(Reference.adjustedEntryYear(state, deviceCalendar: device) == 2026)
        #expect(preview.entryYear == 2027)
        #expect(preview.anchorDate != Reference.resolvedAnchorDate(state, deviceCalendar: device))
        #expect(preview.anchorDate == Reference.resolvedAnchorDate(state, deviceCalendar: storeCalendar))
    }

    @Test("a non-Gregorian store calendar still counts Gregorian years")
    func nonGregorianStoreCalendarCountsGregorianYears() throws {
        let guide = Fixtures.guide("school-no-system", anchorType: .schoolEntryDate)
        let child = Fixtures.child("born-2013", birthDate: Fixtures.instant("2013-05-04T00:00:00Z"))
        for identifier in [Calendar.Identifier.buddhist, .japanese] {
            let store = Fixtures.store(now: Self.now, calendar: Fixtures.calendar(identifier, timeZone: "Asia/Tokyo"))
            store.availableGuides = [guide]
            store.members = [child]
            let preview = try #require(store.guides?.preview(
                guideId: guide.id, childId: child.id, entryYearAdjust: 1, pickedBirthDate: nil
            ))
            #expect(preview.entryYear == 2013 + 6 + 1, "\(identifier)")
        }
    }

    /// The grid's clock is the day it was written, so these clocks sit years from the wall clock: a preview that read
    /// the wall clock would give one count for both.
    @Test("past markers, remaining count and Save follow a store clock years from the wall clock")
    func previewFollowsStoreClock() throws {
        let guide = Fixtures.guide("birth", anchorType: .birthDate)
        let child = Fixtures.child("child-1", birthDate: Fixtures.instant("2026-01-15T03:00:00Z"))
        let calendar = Fixtures.calendar(.gregorian, timeZone: "Asia/Seoul")
        let state = Reference.DetailState(
            guide: guide, selectedChild: child, showDatePicker: false, pickedDate: .distantPast, entryYearAdjust: 0
        )
        for (nowText, remaining) in [("2024-06-01T03:00:00Z", 3), ("2031-06-01T03:00:00Z", 0)] {
            let now = Fixtures.instant(nowText)
            let store = Fixtures.store(now: now, calendar: calendar)
            store.availableGuides = [guide]
            store.members = [child]
            let preview = try #require(store.guides?.preview(
                guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
            ))
            #expect(Reference.futureItemCount(state, deviceCalendar: calendar, now: now) == remaining, "\(nowText)")
            #expect(preview.remainingCount == remaining, "\(nowText)")
            #expect(
                preview.items.map(\.isPast)
                    == Reference.resolvedItems(state, deviceCalendar: calendar, now: now).map(\.isPast),
                "\(nowText)"
            )
            #expect(preview.canSave == (remaining > 0), "\(nowText)")
            #expect(preview.latestBirthDate == now, "\(nowText)")
        }
    }

    @Test("add reports the count of the store clock, not the wall clock")
    func addCountFollowsStoreClock() async throws {
        let repo = MockTodoRepository()
        let now = Fixtures.instant("2024-06-01T03:00:00Z")
        let store = Fixtures.store(now: now, calendar: Fixtures.calendar(.gregorian, timeZone: "Asia/Seoul"), todoRepo: repo)
        let guide = Fixtures.guide("birth", anchorType: .birthDate)
        let child = Fixtures.child("child-1", birthDate: Fixtures.instant("2026-01-15T03:00:00Z"))
        store.availableGuides = [guide]
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [Fixtures.parent(userId: "user-1"), child]
        let service = try #require(store.guides)

        let result = try await service.add(guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil)

        #expect(result == .added(createdCount: guide.items.count))
        #expect(repo.capturedGuide?.items.count == guide.items.count)
    }

    @Test("an unknown Guide or child has no preview")
    func unknownGuideOrChildHasNoPreview() throws {
        let store = Fixtures.store(now: Self.now, calendar: Self.calendars[0])
        store.availableGuides = Self.guides
        store.members = Self.children
        let service = try #require(store.guides)
        #expect(service.preview(guideId: "missing", childId: "born-2013", entryYearAdjust: 0, pickedBirthDate: nil) == nil)
        #expect(service.preview(guideId: "due", childId: "missing", entryYearAdjust: 0, pickedBirthDate: nil) == nil)
    }

    @Test("eligible children equal the GuideDetailView list, an active subscription excluding its child")
    func eligibleChildrenMatchGuideDetailView() throws {
        let store = Fixtures.store(now: Self.now, calendar: Self.calendars[0])
        store.availableGuides = Self.guides
        store.members = Self.children + [Fixtures.parent(userId: "user-1")]
        store.activeGuides = [
            Fixtures.record("rec-due", guideId: "due", subjects: [("unborn", true), ("unborn-undated", false)]),
            Fixtures.record("rec-school", guideId: "school-kr", unsubscribedAt: .distantPast, subjects: [("born-2013", true)])
        ]
        let service = try #require(store.guides)
        var excludedSomeone = false
        for guide in Self.guides {
            let expected = Reference.availableChildren(
                guide: guide, activeGuides: store.activeGuides, childMembers: store.childMembers
            ).map(\.id)
            #expect(service.eligibleChildren(guideId: guide.id).map(\.id) == expected, "\(guide.id)")
            excludedSomeone = excludedSomeone || expected.count < store.childMembers.count
        }
        #expect(excludedSomeone)
        #expect(!service.eligibleChildren(guideId: "due").map(\.id).contains("unborn"))
        #expect(service.eligibleChildren(guideId: "due").map(\.id).contains("unborn-undated"))
    }
}
