import Foundation
import Testing
@testable import Parentodo

@Suite("Calendar month anchor promotion from bundled Guides")
struct MonthAnchorPromotionGuideTests {
    @Test("a bundled calendarMonthAnchor Todo auto-promotes in its anchor month's final week")
    func bundledMonthAnchorPromotesInFinalWeek() throws {
        let guide = try #require(GuideLoader.load(id: "us_ca_kindergarten_launch"))
        let item = try #require(guide.items.first { $0.taskType == .calendarMonthAnchor })
        let anchor = ScheduleResolver.resolveAnchorDate(
            anchorType: guide.anchorType,
            birthDate: try #require(ISO8601DateFormatter().date(from: "2025-03-11T19:00:00Z")),
            isBorn: true,
            schoolSystem: guide.schoolSystem
        )
        let window = ScheduleResolver.resolve(anchor: anchor, rule: item.scheduleRule)
        let todo = Todo(
            id: item.id, guideId: guide.id, title: item.title, scheduleRule: item.scheduleRule, sortOrder: 0,
            windowStart: window.windowStart, windowEnd: window.windowEnd, precision: window.precision, dueAt: nil,
            memo: nil, status: .pending, completedAt: nil, taskType: item.taskType, createdAt: nil
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = try #require(NotificationCivilDate.parse(window.windowStart))
        let anchorMonth = calendar.component(.month, from: start)
        let finalWeek = try #require(calendar.date(byAdding: DateComponents(month: 1, day: -4), to: start))
        let finalWeekAtTen = try #require(calendar.date(bySettingHour: 10, minute: 0, second: 0, of: finalWeek))
        #expect(calendar.component(.month, from: finalWeekAtTen) == anchorMonth)
        #expect(PromotionEngine.checkAutoPromotion(todo: todo, today: finalWeekAtTen) != nil,
                "window \(window.windowStart)..\(window.windowEnd) does not promote on \(finalWeekAtTen.isoDateString)")
    }
}
