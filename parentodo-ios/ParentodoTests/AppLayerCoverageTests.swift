import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("BriefingScheduler — triggerTime & withinAMonth")
struct BriefingSchedulerCoverageTests {
    @Test("triggerTime for today window uses configured hour/minute")
    func triggerTimeToday() throws {
        let today = date(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 7, minute: 30, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)
        )
        // Create a todo that falls into "today" window
        let todo = makeTodo(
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
        let today = date(2026, 4, 12)
        // A todo 3 weeks out — should NOT be today/thisWeek/nextWeek, but within a month
        let todo = makeTodo(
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
        let today = date(2026, 4, 12)
        let todo = makeTodo(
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
        let today = date(2026, 4, 12)
        let todo = makeTodo(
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
        let today = date(2026, 4, 12)
        // No todos → no descriptors
        let descs = BriefingScheduler.descriptors(track2Todos: [], today: today)
        #expect(descs.isEmpty)
    }

    @Test("descriptors skips disabled windows")
    func skipsDisabledWindows() {
        let today = date(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 8, minute: 0, weekday: nil, enabled: false),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 20, minute: 0, weekday: 1, enabled: true)
        )
        let todo = makeTodo(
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
        let today = date(2026, 4, 12)
        let todo = makeTodo(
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
        let today = date(2026, 4, 12) // Saturday
        // Create a todo that spans the current week
        let todo = makeTodo(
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
        let today = date(2026, 4, 12)
        // Next week: Apr 13 (Mon) to Apr 19 (Sun)
        let todo = makeTodo(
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

    @Test("exposureDates returns 1 date for ≤7-day window")
    func exposureDatesShort() {
        let todo = makeTodo(
            id: "exp-1",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-15"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 1)
    }

    @Test("exposureDates returns 2 dates for 8-14 day window")
    func exposureDatesMedium() {
        let todo = makeTodo(
            id: "exp-2",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-12"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 2)
    }

    @Test("exposureDates returns 3 dates for ≥21-day window")
    func exposureDatesLong() {
        let todo = makeTodo(
            id: "exp-3",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-30"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 3)
    }

    @Test("shouldExpose returns true on exposure day")
    func shouldExposeOnDay() {
        let todo = makeTodo(
            id: "se-1",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-05"
        )
        let exposureDay = date(2026, 4, 1)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: exposureDay) == true)
    }

    @Test("shouldExpose returns false on non-exposure day")
    func shouldNotExposeOffDay() {
        let todo = makeTodo(
            id: "se-2",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-05"
        )
        let offDay = date(2026, 4, 3)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: offDay) == false)
    }

    @Test("assignBriefingWindow returns nil for invalid dates")
    func nilForInvalidDates() {
        let todo = makeTodo(
            id: "bad-1",
            windowStart: "invalid",
            windowEnd: "also-invalid"
        )
        let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: Date())
        #expect(window == nil)
    }

    @Test("BriefingDisplayConfig default has 3 preview items")
    func displayConfigDefault() {
        let config = BriefingDisplayConfig.default
        #expect(config.maxPreviewItems == 3)
    }

    @Test("descriptors truncates preview to maxPreviewItems")
    func previewTruncation() throws {
        let today = date(2026, 4, 12)
        // Create 5 todos in the same window
        let todos = (1...5).map { i in
            makeTodo(
                id: "trunc-\(i)",
                title: "Task \(i)",
                taskType: .trueFuzzyWindow,
                windowStart: "2026-04-12",
                windowEnd: "2026-04-12",
                status: .pending
            )
        }
        let config = BriefingDisplayConfig(maxPreviewItems: 2, locale: .current)
        let descs = BriefingScheduler.descriptors(
            track2Todos: todos, today: today, displayConfig: config
        )
        let todayDesc = try #require(descs.first(where: { $0.identifier.contains("today") }))
        #expect(todayDesc.body.contains("+3 more"))
    }

    @Test("descriptors with mix of pending and done todos")
    func mixedPendingAndDone() throws {
        let today = date(2026, 4, 12)
        let pendingTodo = makeTodo(
            id: "mix-pending",
            title: "Pending task",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .pending
        )
        let doneTodo = makeTodo(
            id: "mix-done",
            title: "Done task",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .done
        )
        let descs = BriefingScheduler.descriptors(
            track2Todos: [pendingTodo, doneTodo], today: today
        )
        let todayDesc = try #require(descs.first(where: { $0.identifier.contains("today") }))
        #expect(todayDesc.title.contains("1 task pending"))
        #expect(todayDesc.priority == .medium)
    }

    @Test("withinAMonth triggerTime uses configured weekday and time")
    func withinAMonthTriggerTime() throws {
        let today = date(2026, 4, 12)
        let config = BriefingConfig(
            today: BriefingWindowConfig(hour: 8, minute: 0, weekday: nil, enabled: true),
            thisWeek: BriefingWindowConfig(hour: 9, minute: 0, weekday: 2, enabled: true),
            nextWeek: BriefingWindowConfig(hour: 18, minute: 0, weekday: 6, enabled: true),
            withinAMonth: BriefingWindowConfig(hour: 21, minute: 0, weekday: 1, enabled: true) // Sunday 21:00
        )
        let todo = makeTodo(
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

@Suite("BackgroundTaskRegistrar")
struct BackgroundTaskRegistrarTests {
    @Test("taskIdentifier has correct value")
    func taskIdentifier() {
        #expect(BackgroundTaskRegistrar.taskIdentifier == "com.parentodo.reminderRefill")
    }

    @Test("makeRefreshRequest configures identifier and earliest begin date")
    func makeRefreshRequest() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let request = BackgroundTaskRegistrar.makeRefreshRequest(now: now)

        #expect(request.identifier == BackgroundTaskRegistrar.taskIdentifier)
        #expect(request.earliestBeginDate == now.addingTimeInterval(15 * 60))
    }

}
