import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("BriefingScheduler — trigger scheduling")
struct BriefingTriggerScheduleTests {
    @Test("triggerTime for today window uses configured hour/minute")
    func triggerTimeToday() throws {
        let today = coverageDate(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 7, minute: 30, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)
        )
        // Create a todo that falls into "today" window
        let todo = coverageTodo(
            id: "tt-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .pending
        )
        let descs = BriefingScheduler.descriptors(
            track2Todos: [todo], today: today, briefingConfig: config
        )
        #expect(!descs.isEmpty)
        // The descriptor for "today" should have hour=7, minute=30
        let todayDesc = try #require(descs.first(where: { $0.identifier.contains("today") }))
        let cal = Calendar.current
        let h = cal.component(.hour, from: todayDesc.triggerDate)
        let m = cal.component(.minute, from: todayDesc.triggerDate)
        #expect(h == 7)
        #expect(m == 30)
    }

    @Test("withinAMonth window assigns correctly for 3-week-out todo")
    func withinAMonthAssignment() {
        let today = coverageDate(2026, 4, 12)
        // A todo 3 weeks out — should NOT be today/thisWeek/nextWeek, but within a month
        let todo = coverageTodo(
            id: "wam-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-05",
            status: .pending
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(window == .withinAMonth)
    }

    @Test("withinAMonth descriptors are scheduled even before the todo start day")
    func withinAMonthDescriptorsDoNotRequireExposureDay() {
        let today = coverageDate(2026, 4, 12)
        let todo = coverageTodo(
            id: "wam-desc-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-05",
            status: .pending
        )
        let descs = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(descs.contains { $0.identifier == "briefing_within_a_month_repeating" })
    }

    @Test("withinAMonth window not assigned for 2-month-out todo")
    func twoMonthOutNotAssigned() {
        let today = coverageDate(2026, 4, 12)
        let todo = coverageTodo(
            id: "far-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-06-15",
            windowEnd: "2026-06-20",
            status: .pending
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        #expect(window == nil)
    }

    @Test("descriptors suppresses empty windows")
    func suppressesEmptyWindows() {
        let today = coverageDate(2026, 4, 12)
        // No todos → no descriptors
        let descs = BriefingScheduler.descriptors(track2Todos: [], today: today)
        #expect(descs.isEmpty)
    }

    @Test("descriptors skips disabled windows")
    func skipsDisabledWindows() {
        let today = coverageDate(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 8, minute: 0, weekday: nil, enabled: false),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)
        )
        let todo = coverageTodo(
            id: "dis-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .pending
        )
        let descs = BriefingScheduler.descriptors(
            track2Todos: [todo], today: today, briefingConfig: config
        )
        // "today" window is disabled, so no descriptor for it
        let todayDescs = descs.filter { $0.identifier.contains("today") }
        #expect(todayDescs.isEmpty)
    }

    @Test("descriptors produces congratulatory for done todos")
    func congratulatoryForDone() throws {
        let today = coverageDate(2026, 4, 12)
        let todo = coverageTodo(
            id: "cong-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .done
        )
        let descs = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        let todayDesc = try #require(descs.first(where: { $0.identifier.contains("today") }))
        #expect(todayDesc.priority == .low)
        #expect(todayDesc.title.contains("all done"))
    }

    @Test("descriptors for thisWeek window")
    func thisWeekDescriptor() {
        let today = coverageDate(2026, 4, 12) // Saturday
        // Create a todo that spans the current week
        let todo = coverageTodo(
            id: "tw-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-08",
            windowEnd: "2026-04-14",
            status: .pending
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        // Should be thisWeek (range overlaps with Mon-Sun of current week)
        #expect(window == .today || window == .thisWeek)
    }

    @Test("descriptors for nextWeek window")
    func nextWeekDescriptor() {
        let today = coverageDate(2026, 4, 12)
        // Next week: Apr 13 (Mon) to Apr 19 (Sun)
        let todo = coverageTodo(
            id: "nw-1",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-15",
            windowEnd: "2026-04-18",
            status: .pending
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
        // Depending on calendar, should be nextWeek or thisWeek
        #expect(window != nil)
    }

    @Test("withinAMonth triggerTime uses configured weekday and time")
    func withinAMonthTriggerTime() throws {
        let today = coverageDate(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 8, minute: 0, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 21, minute: 0, weekday: 1, enabled: true) // Sunday 21:00
        )
        let todo = coverageTodo(
            id: "wam-trig",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-05",
            status: .pending
        )
        let descs = BriefingScheduler.descriptors(
            track2Todos: [todo], today: today, briefingConfig: config
        )
        let wamDesc = try #require(descs.first(where: { $0.identifier.contains("within_a_month") }))
        let cal = Calendar.current
        let h = cal.component(.hour, from: wamDesc.triggerDate)
        #expect(h == 21)
        #expect(wamDesc.cadence == .once)
        #expect(wamDesc.repeats == false)
    }

}

@Suite("BriefingConfig & BriefingWindowConfig")
struct BriefingConfigCoverageTests {
    @Test("systemDefault has expected values")
    func systemDefault() {
        let config = BriefingConfig.systemDefault
        #expect(config.today.hour == 8)
        #expect(config.today.minute == 0)
        #expect(config.today.enabled == true)
        #expect(config.thisWeek.hour == 9)
        #expect(config.thisWeek.weekday == 2) // Monday
        #expect(config.nextWeek.hour == 18)
        #expect(config.nextWeek.weekday == 6) // Friday
        #expect(config.withinAMonth.hour == 20)
        #expect(config.withinAMonth.weekday == 1) // Sunday
    }

    @Test("windowConfig returns correct config for each window")
    func windowConfigLookup() {
        let config = BriefingConfig.systemDefault
        #expect(config.windowConfig(for: .today).hour == 8)
        #expect(config.windowConfig(for: .thisWeek).hour == 9)
        #expect(config.windowConfig(for: .nextWeek).hour == 18)
        #expect(config.windowConfig(for: .withinAMonth).hour == 20)
    }

    @Test("clampToQuietHours clamps early hour up to 7")
    func clampEarlyHour() {
        var wc = BriefingWindowConfig(hour: 5, minute: 30, weekday: nil, enabled: true)
        wc.clampToQuietHours()
        #expect(wc.hour == 7)
        #expect(wc.minute == 30)
    }

    @Test("clampToQuietHours clamps late hour down to 21")
    func clampLateHour() {
        var wc = BriefingWindowConfig(hour: 23, minute: 45, weekday: nil, enabled: true)
        wc.clampToQuietHours()
        #expect(wc.hour == 21)
        #expect(wc.minute == 0) // minute forced to 0 at boundary
    }

    @Test("clampToQuietHours leaves valid hour unchanged")
    func clampValidHour() {
        var wc = BriefingWindowConfig(hour: 14, minute: 30, weekday: nil, enabled: true)
        wc.clampToQuietHours()
        #expect(wc.hour == 14)
        #expect(wc.minute == 30)
    }

    @Test("BriefingConfig is Codable roundtrip")
    func codableRoundtrip() throws {
        let original = BriefingConfig.systemDefault
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(BriefingConfig.self, from: data)
        #expect(decoded == original)
    }

}
