import Testing
import Foundation
@testable import Parentodo

@Suite("BriefingWindow")
struct BriefingWindowTests {
    @Test("nil windowStart returns nil window")
    func nilWindowStartReturnsNil() {
        let todo = makeTodo(windowStart: "invalid-date", windowEnd: "2026-04-30")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: date(2026, 4, 10))
        #expect(result == nil)
    }

    @Test("nil windowEnd returns nil window")
    func nilWindowEndReturnsNil() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "not-a-date")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: date(2026, 4, 10))
        #expect(result == nil)
    }

    @Test("todo entirely before this week returns nil")
    func todoBeforeThisWeekReturnsNil() {
        // today is 2026-04-15 (Wednesday); todo ended 2026-03-01
        let today = date(2026, 4, 15)
        let todo = makeTodo(windowStart: "2026-02-01", windowEnd: "2026-03-01")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(result == nil)
    }

    @Test("todo spanning next week only → .nextWeek")
    func todoNextWeekOnly() {
        // today = Monday April 13; next week is April 20–26
        let today = date(2026, 4, 13)
        let todo = makeTodo(windowStart: "2026-04-20", windowEnd: "2026-04-26")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(result == .nextWeek)
    }

    @Test("today exactly on windowStart is .today")
    func todayOnWindowStart() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(windowStart: "2026-04-10", windowEnd: "2026-04-10")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(result == .today)
    }

    @Test("today exactly on windowEnd is .today")
    func todayOnWindowEnd() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-10")
        let result = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(result == .today)
    }

    @Test("8-day window → 2 exposures (start + end)")
    func eightDayWindowTwoExposures() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-09") // 8 days
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 2)
    }

    @Test("14-day window → 2 exposures (start + end)")
    func fourteenDayWindowTwoExposures() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-15") // 14 days
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 2)
    }

    @Test("21-day window → 3 exposures (start + middle + end)")
    func twentyOneDayWindowThreeExposures() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-22") // 21 days
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 3)
    }

    @Test("7-day window → 1 exposure (start only)")
    func sevenDayWindowOneExposure() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-08") // 7 days
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 1)
    }

    @Test("invalid dates → empty exposures")
    func invalidDatesEmptyExposures() {
        let todo = makeTodo(windowStart: "bad", windowEnd: "worse")
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.isEmpty)
    }

    @Test("shouldExpose is false when today is not an exposure date")
    func shouldExposeReturnsFalseWhenNotExposureDay() {
        // 7-day window, exposure only on start
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-08")
        let notStartDay = date(2026, 4, 5)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: notStartDay) == false)
    }

    @Test("shouldExpose is true when today matches exposure date")
    func shouldExposeReturnsTrueOnExposureDay() {
        let todo = makeTodo(windowStart: "2026-04-01", windowEnd: "2026-04-08")
        let startDay = date(2026, 4, 1)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: startDay) == true)
    }

    /// Progressive exposure: a ≥21-day window todo should only be included in the
    /// briefing on start / middle / end dates, not on intermediate days.
    @Test("progressive exposure: long window todo suppressed on non-exposure day")
    func progressiveExposureSuppressesLongWindow() {
        // 30-day window: 4/10 (start), 4/25 (middle), 5/10 (end) are exposure dates.
        // Day 4/15 is between start and middle — not an exposure date.
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-05-10",
            status: .pending
        )
        let offDay = date(2026, 4, 15)
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: offDay)
        // No window briefing should be emitted because no todo exposes today.
        #expect(result.isEmpty)
    }

    /// Progressive exposure: same long-window todo IS included on its start date.
    @Test("progressive exposure: long window todo included on start date")
    func progressiveExposureIncludesStartDate() {
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-05-10",
            status: .pending
        )
        let startDay = date(2026, 4, 10)
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: startDay)
        #expect(!result.isEmpty)
    }

}

@Suite("BriefingConfig")
struct BriefingConfigTests {
    @Test("systemDefault today window is 08:00 enabled")
    func systemDefaultToday() {
        let config = BriefingConfig.systemDefault
        #expect(config.today.hour == 8)
        #expect(config.today.minute == 0)
        #expect(config.today.enabled == true)
        #expect(config.today.weekday == nil)
    }

    @Test("systemDefault thisWeek is Monday 09:00 enabled")
    func systemDefaultThisWeek() {
        let config = BriefingConfig.systemDefault
        #expect(config.thisWeek.hour == 9)
        #expect(config.thisWeek.minute == 0)
        #expect(config.thisWeek.weekday == 2) // Monday
        #expect(config.thisWeek.enabled == true)
    }

    @Test("systemDefault nextWeek is Friday 18:00 enabled")
    func systemDefaultNextWeek() {
        let config = BriefingConfig.systemDefault
        #expect(config.nextWeek.hour == 18)
        #expect(config.nextWeek.minute == 0)
        #expect(config.nextWeek.weekday == 6) // Friday
        #expect(config.nextWeek.enabled == true)
    }

    @Test("clampToQuietHours clamps hour below 7 to 7")
    func clampsBelowMinHour() {
        var window = BriefingWindowConfig(hour: 5, minute: 30, weekday: nil, enabled: true)
        window.clampToQuietHours()
        #expect(window.hour == 7)
        #expect(window.minute == 30)
    }

    @Test("clampToQuietHours clamps hour above 21 to 21 with minute=0")
    func clampsAboveMaxHour() {
        var window = BriefingWindowConfig(hour: 23, minute: 45, weekday: nil, enabled: true)
        window.clampToQuietHours()
        #expect(window.hour == 21)
        #expect(window.minute == 0)
    }

    @Test("clampToQuietHours at boundary 21 clamps minute to 0")
    func clampsMinuteAtBoundaryHour() {
        var window = BriefingWindowConfig(hour: 21, minute: 30, weekday: nil, enabled: true)
        window.clampToQuietHours()
        #expect(window.hour == 21)
        #expect(window.minute == 0)
    }

    @Test("clampToQuietHours in quiet hours range leaves hour unchanged")
    func noClampWithinRange() {
        var window = BriefingWindowConfig(hour: 10, minute: 15, weekday: nil, enabled: true)
        window.clampToQuietHours()
        #expect(window.hour == 10)
        #expect(window.minute == 15)
    }

    @Test("BriefingConfig is Equatable")
    func equatable() {
        let a = BriefingConfig.systemDefault
        let b = BriefingConfig.systemDefault
        #expect(a == b)
    }

    @Test("BriefingWindowConfig is Codable round-trip")
    func codableRoundTrip() throws {
        let original = BriefingWindowConfig(hour: 9, minute: 30, weekday: 2, enabled: true)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(BriefingWindowConfig.self, from: data)
        #expect(decoded == original)
    }

}
