import Foundation
import Testing
@testable import Parentodo

/// S-6 (owner decision 2026-11-22): a Guide add that creates no Todo because every item has
/// already ended tells the parent so. The notice stays on the device until it is dismissed,
/// so a queued add that drains late is still shown at the next launch, once.
@Suite("Guide ended notice", .serialized) @MainActor
struct GuideEndedNoticeTests {
    private static let today = "2026-06-15"

    @Test("a recorded notice survives a relaunch and is gone after it is dismissed")
    func noticeSurvivesRelaunchUntilDismissed() throws {
        let defaults = try Self.isolatedDefaults()
        let notice = GuideEndedNotice(familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups")

        GuideEndedNoticeLog(defaults: defaults).record(notice)
        let relaunched = GuideEndedNoticeLog(defaults: defaults)

        #expect(relaunched.pending(familyId: "family-1") == notice)
        relaunched.dismiss(notice)
        #expect(GuideEndedNoticeLog(defaults: defaults).pending(familyId: "family-1") == nil)
    }

    @Test("the same Guide ending for two children is one notice, and another family does not see it")
    func repeatsMergeAndFamiliesStayApart() throws {
        let log = GuideEndedNoticeLog(defaults: try Self.isolatedDefaults())
        let notice = GuideEndedNotice(familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups")

        log.record(notice)
        log.record(GuideEndedNotice(familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups"))

        #expect(log.notices == [notice])
        #expect(log.pending(familyId: "family-2") == nil)
    }

    @Test("the notice names the Guide and says no Todos were added")
    func messageNamesTheGuide() {
        let notice = GuideEndedNotice(familyId: "family-1", guideId: "guide-1", guideTitle: "Newborn checkups")

        #expect(notice.message == "All items in “Newborn checkups” have already ended, so no Todos were added.")
    }

    @Test("the notice copy ships in every app language")
    func noticeCopyShipsInEveryLanguage() throws {
        let missing = "__missing__"
        for key in ["home.alert.guide_items_ended.title", "home.alert.guide_items_ended.message"] {
            for language in ["en", "ja", "ko"] {
                let languageBundle = Bundle.main.path(forResource: language, ofType: "lproj")
                    .flatMap { Bundle(path: $0) }
                let bundle = try #require(language == "en" ? languageBundle ?? .main : languageBundle)
                let value = bundle.localizedString(forKey: key, value: missing, table: "Home")
                #expect(value != missing, "\(key) missing in \(language)")
            }
        }
    }

    @Test("adding a Guide whose items have all ended leaves a notice naming it")
    func allEndedAddLeavesNotice() async throws {
        let repo = MockTodoRepository()
        let store = try makeStore(repo: repo)

        try await store.createFromGuide(
            guide: makeGuide(items: [item(id: "ended", startDay: -10, lengthDays: 3)]),
            memberId: "child-1",
            anchorDate: Self.anchor
        )

        #expect(repo.createTodosCalled == false)
        #expect(
            store.guideEndedNotice == GuideEndedNotice(familyId: "family-1", guideId: "guide-1", guideTitle: "Guide")
        )
    }

    @Test("adding a Guide with an item still open leaves no notice")
    func openItemAddLeavesNoNotice() async throws {
        let store = try makeStore(repo: MockTodoRepository())

        try await store.createFromGuide(
            guide: makeGuide(items: [
                item(id: "ended", startDay: -10, lengthDays: 3),
                item(id: "upcoming", startDay: 3, lengthDays: 1)
            ]),
            memberId: "child-1",
            anchorDate: Self.anchor
        )

        #expect(store.guideEndedNotice == nil)
    }

    @Test("dismissing the notice shows it only once")
    func dismissShowsOnce() async throws {
        let store = try makeStore(repo: MockTodoRepository())
        try await store.createFromGuide(
            guide: makeGuide(items: [item(id: "ended", startDay: -10, lengthDays: 3)]),
            memberId: "child-1",
            anchorDate: Self.anchor
        )

        store.dismissGuideEndedNotice()

        #expect(store.guideEndedNotice == nil)
        #expect(store.guideEndedNotices.notices.isEmpty)
    }

    // MARK: - Fixtures

    private static func isolatedDefaults() throws -> UserDefaults {
        let suite = "guide-ended-notice-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// The anchor is today, so an item's window starts at anchor + its rule distance.
    private static var anchor: Date { civilNoon(today) }

    private static func civilNoon(_ value: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = value.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .distantPast
    }

    private func makeStore(repo: MockTodoRepository) throws -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo, clock: { Self.civilNoon(Self.today) })
        store.guideEndedNotices = GuideEndedNoticeLog(defaults: try Self.isolatedDefaults())
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1", name: "Parent", role: MemberRole.parent.rawValue,
                gender: "female", isBorn: true, birthDate: nil, userId: "user-1"
            ),
            FamilyMemberInfo(
                id: "child-1", name: "Child", role: MemberRole.child.rawValue,
                gender: "Boy", isBorn: true, birthDate: nil
            )
        ]
        return store
    }

    private func makeGuide(items: [GuideItem]) -> Guide {
        Guide(
            id: "guide-1",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Guide subtitle",
            icon: "calendar",
            items: items
        )
    }

    private func item(id: String, startDay: Int, lengthDays: Int) -> GuideItem {
        GuideItem(
            id: id,
            title: "Item \(id)",
            scheduleRule: ScheduleRule(
                distance: DateComponents(day: startDay),
                windowDuration: .components(DateComponents(day: lengthDays))
            ),
            sortOrder: startDay + 100,
            taskType: nil
        )
    }
}
