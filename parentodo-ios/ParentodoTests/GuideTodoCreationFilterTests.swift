import Foundation
import Testing
@testable import Parentodo

@Suite("Guide Todo Creation Filter")
struct GuideTodoCreationFilterTests {

    @Test("subscription creation skips past guide items and keeps items ending today or later")
    func filtersGuideItemsByResolvedWindowEnd() throws {
        let anchorDate = try #require(Date.fromISODateString("2026-05-31"))
        let today = try #require(Date.fromISODateString("2026-05-31"))
        let guide = Guide(
            id: "filter-guide",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Filter Guide",
            subtitle: "For guide creation filter tests",
            icon: "calendar",
            items: [
                GuideItem(
                    id: "past",
                    title: "Past backlog",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: -10),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 1,
                    taskType: .preEventCountdown
                ),
                GuideItem(
                    id: "ends-today",
                    title: "Ends today",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: -1),
                        windowDuration: .components(DateComponents(day: 1))
                    ),
                    sortOrder: 2,
                    taskType: .preEventCountdown
                ),
                GuideItem(
                    id: "future",
                    title: "Future item",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
                    sortOrder: 3,
                    taskType: .annualCalendarEvent
                )
            ]
        )

        let createdItems = GuideTodoCreationFilter.itemsToCreate(
            guide: guide,
            anchorDate: anchorDate,
            today: today,
            calendar: Calendar(identifier: .gregorian)
        )

        #expect(createdItems.map(\.item.id) == ["ends-today", "future"])
        #expect(createdItems.map(\.item.sortOrder) == [2, 3])
        #expect(createdItems.map(\.window.windowEnd) == ["2026-05-31", "2026-06-01"])
    }
}
