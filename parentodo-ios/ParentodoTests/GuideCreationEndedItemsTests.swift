import Testing
import Foundation
@testable import Parentodo

/// SR-029 (Q-11): adding a Guide creates no Todo whose window already ended
/// (window_end < today). An item that ends today is still created, and the
/// assignment screen marks exactly the items that are not created.
@Suite("Guide creation skips ended items", .serialized) @MainActor
struct GuideCreationEndedItemsTests {
    private static let today = "2026-06-15"

    @Test("adding a Guide sends only the items whose window has not ended")
    func addingAGuideSendsOnlyUnendedItems() async throws {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)

        try await store.createFromGuide(guide: makeGuide(), memberId: "child-1", anchorDate: Self.anchor)

        #expect(repo.capturedGuide?.items.map(\.id) == ["ends-today", "upcoming"])
    }

    @Test("the past marker uses the window end, so an item that started earlier but ends today is not past")
    func pastMarkerUsesWindowEnd() {
        let windows = makeGuide().items.map {
            ($0.id, ScheduleResolver.resolve(anchor: Self.anchor, rule: $0.scheduleRule))
        }

        #expect(windows.first { $0.0 == "ends-today" }?.1.windowEnd == Self.today)
        #expect(windows.filter { GuideCreationItems.hasEnded($0.1, today: Self.today) }.map(\.0) == ["ended"])
    }

    @Test("a Guide whose items have all ended is not sent")
    func allEndedGuideIsNotSent() async {
        let repo = MockTodoRepository()
        let store = makeStore(repo: repo)
        let guide = makeGuide(items: [item(id: "ended", startDay: -10, lengthDays: 3)])

        await #expect(throws: (any Error).self) {
            try await store.createFromGuide(guide: guide, memberId: "child-1", anchorDate: Self.anchor)
        }
        #expect(repo.createTodosCalled == false)
    }

    // MARK: - Fixtures

    /// The anchor is today, so an item's window starts at anchor + its rule distance.
    private static var anchor: Date { civilNoon(today) }

    private static func civilNoon(_ value: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = value.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .distantPast
    }

    private func makeStore(repo: MockTodoRepository) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: repo, clock: { Self.civilNoon(Self.today) })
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

    private func makeGuide(items: [GuideItem]? = nil) -> Guide {
        Guide(
            id: "guide-1",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Guide",
            subtitle: "Guide subtitle",
            icon: "calendar",
            items: items ?? [
                item(id: "ended", startDay: -10, lengthDays: 3),
                item(id: "ends-today", startDay: -5, lengthDays: 6),
                item(id: "upcoming", startDay: 3, lengthDays: 1)
            ]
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
