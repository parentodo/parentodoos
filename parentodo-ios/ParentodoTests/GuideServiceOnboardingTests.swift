import Foundation
import Testing
@testable import Parentodo

/// S2: GuideService onboarding and add against the OnboardingFlowViewModel, GuideSelectionView and
/// GuideDetailView code they replaced.
@Suite("GuideService onboarding and add") @MainActor
struct GuideServiceOnboardingTests {
    private typealias Fixtures = GuideServiceFixtures
    private typealias Reference = GuideLogicReference

    private static let now = Fixtures.instant("2026-11-27T03:00:00Z")
    private static let calendar = Fixtures.calendar(.gregorian, timeZone: "Asia/Seoul")

    /// Every anchor type and two Guides for a born child, so no test depends on the simulator's region.
    private static let guides = [
        Fixtures.guide("birth-a", anchorType: .birthDate),
        Fixtures.guide("birth-b", anchorType: .birthDate),
        Fixtures.guide("school", anchorType: .schoolEntryDate, schoolSystem: .koreanElementary),
        Fixtures.guide("due", anchorType: .dueDate),
        Fixtures.guide("wedding", anchorType: .weddingDate)
    ]

    private static var guideLists: [[Guide]] {
        [guides] + ["KR", "JP", "US"].map { GuideLoader.loadAll(region: $0) }
    }

    private static func child(isBorn: Bool) -> Child {
        Child(name: "Child", birthday: "2024/01/01", gender: .male, avatarStyle: .baby, isBorn: isBorn)
    }

    @Test("Guide.isApplicable is the onboarding anchor match for every anchor type")
    func isApplicableIsTheOnboardingMatch() {
        for anchorType in [AnchorType.birthDate, .dueDate, .schoolEntryDate, .weddingDate] {
            for isBorn in [true, false] {
                let guide = Fixtures.guide("g", anchorType: anchorType)
                #expect(
                    guide.isApplicable(to: Self.child(isBorn: isBorn))
                        == Reference.anchorTypeMatches(anchorType, isBorn: isBorn),
                    "\(anchorType) born=\(isBorn)"
                )
            }
        }
    }

    @Test("onboarding adds equal the OnboardingFlowViewModel loop, including short input and member lists")
    func onboardingAddsMatchTheViewModelLoop() throws {
        let store = Fixtures.store(now: Self.now, calendar: Self.calendar)
        let service = try #require(store.guides)
        let children = [Self.child(isBorn: true), Self.child(isBorn: false), Self.child(isBorn: true)]
        let inputs = [
            ChildInput(name: "a", gender: "Boy", birthDate: Fixtures.instant("2024-01-01T03:00:00Z"), isBorn: true),
            ChildInput(name: "b", gender: "Girl", birthDate: Fixtures.instant("2027-03-01T03:00:00Z"), isBorn: false),
            ChildInput(name: "c", gender: "Boy", birthDate: Fixtures.instant("2013-05-04T03:00:00Z"), isBorn: true)
        ]
        let memberLists = [["m1", "m2", "m3"], ["m1", "m2"], []]
        for guides in Self.guideLists {
            let allIds = Set(guides.map(\.id))
            try #require(!allIds.isEmpty)
            let selections: [Set<String>] = [allIds.union(["unknown-guide"]), Set(allIds.prefix(1)), []]
            var sawAdds = false
            for selection in selections {
                for memberIds in memberLists {
                    for inputCount in [3, 1] {
                        let expected = Reference.onboardingAdds(
                            childMemberIds: memberIds, selectedGuideIds: selection,
                            children: children, childInputs: Array(inputs.prefix(inputCount)), allGuides: guides
                        )
                        let adds = service.onboardingAdds(
                            selection, children: children,
                            childInputs: Array(inputs.prefix(inputCount)), childMemberIds: memberIds, from: guides
                        ).map {
                            Reference.OnboardingAdd(guideId: $0.guide.id, memberId: $0.memberId, anchorDate: $0.anchorDate)
                        }
                        #expect(adds == expected, "\(selection.count) Guides, members \(memberIds), inputs \(inputCount)")
                        sawAdds = sawAdds || !expected.isEmpty
                    }
                }
            }
            #expect(sawAdds, "\(guides.map(\.id))")
        }
    }

    @Test("addForOnboarding stops at the first failure and sends nothing after it")
    func addForOnboardingStopsAtFirstFailure() async throws {
        let repo = MockTodoRepository()
        let store = Fixtures.store(now: Self.now, calendar: Self.calendar, todoRepo: repo)
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [Fixtures.parent(userId: "user-1")]
        let service = try #require(store.guides)
        let bornGuides = Self.guides.filter { $0.isApplicable(to: Self.child(isBorn: true)) }
        try #require(bornGuides.count >= 2)
        let input = ChildInput(name: "a", gender: "Boy", birthDate: Self.now, isBorn: true)

        // The empty member id fails the Guide create validation, so the second add throws.
        await #expect(throws: (any Error).self) {
            try await service.addForOnboarding(
                Set(bornGuides.map(\.id)),
                children: [Self.child(isBorn: true), Self.child(isBorn: true)],
                childInputs: [input, input],
                childMemberIds: ["m1", ""],
                from: bornGuides
            )
        }
        #expect(repo.capturedGuideId == bornGuides[0].id)
        #expect(repo.capturedMemberId == "m1")
    }

    @Test("the onboarding catalog equals the GuideSelectionView list and its per-Guide child count")
    func catalogMatchesGuideSelectionView() throws {
        let store = Fixtures.store(now: Self.now, calendar: Self.calendar)
        let service = try #require(store.guides)
        let childLists: [[Child]] = [
            [],
            [Self.child(isBorn: true)],
            [Self.child(isBorn: false)],
            [Self.child(isBorn: true), Self.child(isBorn: false), Self.child(isBorn: true)]
        ]
        for guides in Self.guideLists {
            for children in childLists {
                let catalog = service.catalog(for: children, from: guides)
                let expected = Reference.onboardingGuides(children: children, guides: guides)
                let label = "\(guides.map(\.id)), \(children.count) children"
                #expect(catalog.map(\.guide.id) == expected.map(\.id), "\(label)")
                #expect(
                    catalog.map(\.matchingChildCount) == expected.map { Reference.targetCount(guide: $0, children: children) },
                    "\(label)"
                )
            }
        }
        for children in childLists {
            #expect(!service.catalog(for: children, from: Self.guides).isEmpty, "\(children.count) children")
            #expect(
                service.catalog(for: children).map(\.guide.id)
                    == service.catalog(for: children, from: GuideLoader.loadAll()).map(\.guide.id),
                "the default list is the device region's bundle"
            )
        }
        #expect(service.catalog(for: []).map(\.guide.id) == GuideLoader.loadAll().map(\.id))
    }

    @Test("add sends the anchor the preview shows and reports the items not yet ended")
    func addSendsThePreviewAnchor() async throws {
        let repo = MockTodoRepository()
        let store = Fixtures.store(now: Self.now, calendar: Self.calendar, todoRepo: repo)
        let guide = Fixtures.guide("birth", anchorType: .birthDate)
        let child = Fixtures.child("child-1", birthDate: Fixtures.instant("2026-01-15T03:00:00Z"))
        store.availableGuides = [guide]
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [Fixtures.parent(userId: "user-1"), child]
        let service = try #require(store.guides)
        let preview = try #require(service.preview(
            guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil
        ))
        try #require(preview.remainingCount > 0 && preview.remainingCount < guide.items.count)

        let result = try await service.add(guideId: guide.id, childId: child.id, entryYearAdjust: 0, pickedBirthDate: nil)

        #expect(result == .added(createdCount: preview.remainingCount))
        #expect(repo.capturedGuideAnchorDate == preview.anchorDate)
        #expect(repo.capturedMemberId == child.id)
        #expect(repo.capturedGuide?.items.count == preview.remainingCount)
    }

    @Test("a child without a birth date sends the picked date only after Confirm")
    func pickedBirthDateIsSentOnlyAfterConfirm() async throws {
        let repo = MockTodoRepository()
        let now = Fixtures.instant("2031-06-01T03:00:00Z")
        let store = Fixtures.store(now: now, calendar: Self.calendar, todoRepo: repo)
        let guide = Fixtures.guide("birth", anchorType: .birthDate)
        let undated = Fixtures.child("undated", birthDate: nil)
        store.availableGuides = [guide]
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [Fixtures.parent(userId: "user-1"), undated]
        let service = try #require(store.guides)
        var selection = GuideChildSelectionState()

        service.select(undated, in: &selection)
        #expect(selection.showDatePicker)
        #expect(selection.showsBirthDatePicker)
        #expect(selection.pickerDate == now)

        let picked = Fixtures.instant("2031-01-15T03:00:00Z")
        selection.pickerDate = picked
        let whilePicking = try #require(service.preview(guideId: guide.id, selection: selection))
        #expect(whilePicking.anchorDate == nil)
        #expect(!whilePicking.canSave)
        #expect(try await service.add(guideId: guide.id, selection: selection) == .notReady)
        #expect(repo.createTodosCalled == false)

        selection.confirmBirthDate()
        let anchor = ScheduleResolver.resolveAnchorDate(
            anchorType: guide.anchorType, birthDate: picked, isBorn: true, schoolSystem: nil
        )
        let confirmed = try #require(service.preview(guideId: guide.id, selection: selection))
        #expect(confirmed.anchorDate == anchor)
        #expect(confirmed.canSave)

        let result = try await service.add(guideId: guide.id, selection: selection)

        #expect(result == .added(createdCount: confirmed.remainingCount))
        #expect(repo.capturedGuideAnchorDate == anchor)
        #expect(repo.capturedMemberId == undated.id)
    }

    @Test("the picker's date is fixed when it first opens and kept across children")
    func pickerDateIsFixedWhenThePickerFirstOpens() throws {
        let store = Fixtures.store(now: Self.now, calendar: Self.calendar)
        let first = Fixtures.child("first", birthDate: nil)
        let dated = Fixtures.child("dated", birthDate: Fixtures.instant("2020-02-02T03:00:00Z"))
        let second = Fixtures.child("second", birthDate: nil)
        store.members = [first, dated, second]
        let service = try #require(store.guides)
        var selection = GuideChildSelectionState()

        service.select(dated, in: &selection)
        #expect(!selection.showDatePicker)

        service.select(first, in: &selection)
        #expect(selection.pickerDate == Self.now)
        let picked = Fixtures.instant("2025-05-05T03:00:00Z")
        selection.pickerDate = picked
        selection.confirmBirthDate()

        service.select(second, in: &selection)
        #expect(selection.showDatePicker)
        #expect(selection.pickerDate == picked)
        #expect(selection.pickedBirthDate == nil)
    }

    @Test("a child picked with a birth date that the store then loses has no anchor")
    func childThatLosesItsBirthDateHasNoAnchor() async throws {
        let repo = MockTodoRepository()
        let store = Fixtures.store(now: Self.now, calendar: Self.calendar, todoRepo: repo)
        let guide = Fixtures.guide("birth", anchorType: .birthDate)
        let undated = Fixtures.child("undated", birthDate: nil)
        let dated = Fixtures.child("child-1", birthDate: Fixtures.instant("2026-01-15T03:00:00Z"))
        store.availableGuides = [guide]
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [Fixtures.parent(userId: "user-1"), undated, dated]
        let service = try #require(store.guides)
        var selection = GuideChildSelectionState()
        service.select(undated, in: &selection)
        selection.pickerDate = Fixtures.instant("2025-05-05T03:00:00Z")
        selection.confirmBirthDate()
        service.select(dated, in: &selection)
        try #require(service.preview(guideId: guide.id, selection: selection)?.anchorDate != nil)

        store.members = [Fixtures.parent(userId: "user-1"), undated, Fixtures.child("child-1", birthDate: nil)]
        let preview = try #require(service.preview(guideId: guide.id, selection: selection))

        #expect(!selection.showsBirthDatePicker)
        #expect(preview.anchorDate == nil)
        #expect(!preview.canSave)
        #expect(try await service.add(guideId: guide.id, selection: selection) == .notReady)
        #expect(repo.createTodosCalled == false)
    }

    @Test("add sends nothing without a family or a confirmed birth date, as Save did")
    func addWithoutFamilyOrAnchorSendsNothing() async throws {
        let repo = MockTodoRepository()
        let store = Fixtures.store(now: Self.now, calendar: Self.calendar, todoRepo: repo)
        let guide = Fixtures.guide("birth", anchorType: .birthDate)
        store.availableGuides = [guide]
        store.members = [
            Fixtures.parent(userId: "user-1"),
            Fixtures.child("dated", birthDate: Self.now),
            Fixtures.child("undated", birthDate: nil)
        ]
        let service = try #require(store.guides)

        let noFamily = try await service.add(guideId: guide.id, childId: "dated", entryYearAdjust: 0, pickedBirthDate: nil)
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        let noBirthDate = try await service.add(
            guideId: guide.id, childId: "undated", entryYearAdjust: 0, pickedBirthDate: nil
        )

        #expect(noFamily == .notReady)
        #expect(noBirthDate == .notReady)
        #expect(repo.createTodosCalled == false)
    }
}
