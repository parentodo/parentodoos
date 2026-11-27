import Foundation
import Testing
@testable import Parentodo

/// S2: GuideService subscription lists, Todo queries and Home notice against the NewEditViewModel,
/// SettingViewModel and HomeView code they replaced.
@Suite("GuideService subscriptions and notices") @MainActor
struct GuideServiceSubscriptionTests {
    private typealias Fixtures = GuideServiceFixtures
    private typealias Reference = GuideLogicReference

    private static let now = Fixtures.instant("2026-11-27T03:00:00Z")

    private func makeStore(repo: MockTodoRepository = MockTodoRepository()) -> FamilyDataStore {
        let store = Fixtures.store(now: Self.now, calendar: Fixtures.calendar(.gregorian, timeZone: "Asia/Seoul"), todoRepo: repo)
        store.familyId = "family-1"
        store.availableGuides = [
            Fixtures.guide("guide-a", anchorType: .birthDate),
            Fixtures.guide("guide-b", anchorType: .dueDate)
        ]
        store.activeGuides = [
            Fixtures.record(
                "rec-a", guideId: "guide-a", pendingUpgradeTo: 2,
                subjects: [("child-1", true), ("child-2", false)]
            ),
            Fixtures.record("rec-b", guideId: "guide-b", unsubscribedAt: .distantPast, subjects: [("child-3", true)]),
            Fixtures.record("rec-retired", guideId: "retired-guide", subjects: [("child-1", true)])
        ]
        return store
    }

    @Test("subscribed equals NewEdit's Guide list: unsubscribed records stay, records without a bundled Guide drop")
    func subscribedMatchesNewEditList() throws {
        let store = makeStore()
        let service = try #require(store.guides)
        let items = service.subscribed.compactMap { summary in
            summary.guide.map {
                Reference.NewEditGuideItem(recordId: summary.record.id, title: $0.displayTitle, icon: $0.icon)
            }
        }

        #expect(service.subscribed.allSatisfy { $0.guide != nil })
        #expect(items == Reference.guideDisplayItems(activeGuides: store.activeGuides, availableGuides: store.availableGuides))
        #expect(items.map(\.recordId) == ["rec-a", "rec-b"])
    }

    @Test("managed equals the Settings rows: unsubscribed records drop, records without a bundled Guide stay")
    func managedMatchesSettingRows() throws {
        let store = makeStore()
        let service = try #require(store.guides)
        let rows = service.managed.map {
            Reference.SettingRow(recordId: $0.record.id, guideId: $0.guide?.id, hasPendingUpgrade: $0.hasPendingUpgrade)
        }

        #expect(rows == Reference.settingRows(records: store.activeGuides, availableGuides: store.availableGuides))
        #expect(rows.map(\.recordId) == ["rec-a", "rec-retired"])
        #expect(rows.first?.hasPendingUpgrade == true)
    }

    @Test("covered members equal NewEdit's set, unsubscribed subscriptions included, before the visible-card filter")
    func coveredMembersMatchNewEdit() throws {
        let store = makeStore()
        let service = try #require(store.guides)
        let visible: Set<String> = ["child-1", "child-2", "child-9"]
        for record in store.activeGuides {
            #expect(
                service.coveredMemberIds(of: record).intersection(visible)
                    == Reference.coveredMemberIds(for: record, visible: visible),
                "\(record.id)"
            )
        }
        #expect(service.coveredMemberIds(of: store.activeGuides[0]) == ["child-1", "child-2"])
    }

    @Test("the latest active window end equals NewEdit's month chip bound")
    func latestActiveWindowEndMatchesMonthChips() throws {
        let store = makeStore()
        store.todos = [
            todo("t1", guideId: "rec-a", status: .pending, windowEnd: "2027-01-31"),
            todo("t2", guideId: "rec-a", status: .done, windowEnd: "2027-05-31"),
            todo("t3", guideId: "rec-a", status: .pending, windowEnd: "2026-12-31"),
            todo("t4", guideId: "rec-b", status: .pending, windowEnd: "2028-01-31"),
            todo("t5", guideId: nil, status: .pending, windowEnd: "2029-01-31")
        ]
        let service = try #require(store.guides)
        for record in store.activeGuides {
            #expect(
                service.latestActiveWindowEnd(guideId: record.id)
                    == Reference.monthChipsMaxEnd(selectedGuide: record, todos: store.todos),
                "\(record.id)"
            )
        }
        #expect(service.latestActiveWindowEnd(guideId: "rec-a") == "2027-01-31")
    }

    @Test("an upgrade notice is shown before an ended-items notice, as Home did, and each dismisses its own")
    func noticeMatchesHomePriority() throws {
        let store = makeStore()
        let ended = GuideEndedNotice(familyId: "family-1", guideId: "guide-a", guideTitle: "Guide A")
        store.guideEndedNotices.record(ended)
        store.guideUpgradeNotice = "An upgrade is available."
        let service = try #require(store.guides)

        #expect(service.notice == Reference.guideNotice(upgradeNotice: store.guideUpgradeNotice, endedNotice: ended))
        #expect(service.notice == .upgrade("An upgrade is available."))
        service.dismiss(.upgrade("An upgrade is available."))
        #expect(store.guideUpgradeNotice == nil)
        #expect(service.notice == .ended(ended))
        service.dismiss(.ended(ended))
        #expect(service.notice == nil)
    }

    @Test("unsubscribe and approveUpgrade go to the store")
    func unsubscribeAndApproveGoToTheStore() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let service = try #require(store.guides)

        try await service.approveUpgrade(store.activeGuides[0])
        try await service.unsubscribe(store.activeGuides[0])

        #expect(repo.approveGuideUpgradeCalled)
        #expect(repo.unsubscribeGuideCalled)
        #expect(store.activeGuides[0].unsubscribedAt != nil)
    }

    @Test("NewEdit lists the subscribed Guides through the view model: unsubscribed stay, a record without a bundled Guide drops")
    func newEditViewModelListsSubscribedGuides() {
        let store = makeStore()
        let viewModel = NewEditViewModel(store: store)
        let titles = store.availableGuides.map(\.displayTitle)

        #expect(viewModel.guideDisplayItems.map(\.record.id) == ["rec-a", "rec-b"])
        #expect(viewModel.guideDisplayItems.map(\.title) == titles)
    }

    private func todo(_ id: String, guideId: String?, status: TodoStatus, windowEnd: String) -> Todo {
        Todo(
            id: id, guideId: guideId, title: id, sortOrder: 0, windowStart: "2026-01-01", windowEnd: windowEnd,
            precision: .day, dueAt: nil, memo: nil, status: status, completedAt: nil, taskType: nil, createdAt: nil
        )
    }
}
