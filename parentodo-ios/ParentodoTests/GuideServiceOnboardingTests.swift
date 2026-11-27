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
        let allIds = Set(GuideLoader.loadAll().map(\.id))
        try #require(!allIds.isEmpty)
        let selections: [Set<String>] = [allIds.union(["unknown-guide"]), Set(allIds.prefix(1)), []]
        let memberLists = [["m1", "m2", "m3"], ["m1", "m2"], []]
        var sawAdds = false
        for selection in selections {
            for memberIds in memberLists {
                for inputCount in [3, 1] {
                    let expected = Reference.onboardingAdds(
                        childMemberIds: memberIds, selectedGuideIds: selection,
                        children: children, childInputs: Array(inputs.prefix(inputCount))
                    )
                    let adds = service.onboardingAdds(
                        selection, children: children,
                        childInputs: Array(inputs.prefix(inputCount)), childMemberIds: memberIds
                    ).map { Reference.OnboardingAdd(guideId: $0.guide.id, memberId: $0.memberId, anchorDate: $0.anchorDate) }
                    #expect(adds == expected, "\(selection.count) Guides, members \(memberIds), inputs \(inputCount)")
                    sawAdds = sawAdds || !expected.isEmpty
                }
            }
        }
        #expect(sawAdds)
    }

    @Test("addForOnboarding stops at the first failure and sends nothing after it")
    func addForOnboardingStopsAtFirstFailure() async throws {
        let repo = MockTodoRepository()
        let store = Fixtures.store(now: Self.now, calendar: Self.calendar, todoRepo: repo)
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [Fixtures.parent(userId: "user-1")]
        let service = try #require(store.guides)
        let bornGuides = GuideLoader.loadAll().filter { $0.isApplicable(to: Self.child(isBorn: true)) }
        try #require(bornGuides.count >= 2)
        let input = ChildInput(name: "a", gender: "Boy", birthDate: Self.now, isBorn: true)

        // The empty member id fails the Guide create validation, so the second add throws.
        await #expect(throws: (any Error).self) {
            try await service.addForOnboarding(
                Set(bornGuides.map(\.id)),
                children: [Self.child(isBorn: true), Self.child(isBorn: true)],
                childInputs: [input, input],
                childMemberIds: ["m1", ""]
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
        for children in childLists {
            let catalog = service.catalog(for: children)
            let expected = Reference.onboardingGuides(children: children)
            #expect(catalog.map(\.guide.id) == expected.map(\.id), "\(children.count) children")
            #expect(
                catalog.map(\.matchingChildCount) == expected.map { Reference.targetCount(guide: $0, children: children) },
                "\(children.count) children"
            )
        }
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
