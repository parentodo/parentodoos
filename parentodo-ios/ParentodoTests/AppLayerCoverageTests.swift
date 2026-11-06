import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("BriefingScheduler — triggerTime & withinAMonth")
struct BriefingSchedulerCoverageTests {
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
