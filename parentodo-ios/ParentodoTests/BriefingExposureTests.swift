import Testing
import Foundation
import UserNotifications
@testable import Parentodo

@Suite("BriefingScheduler — exposure and content")
struct BriefingExposureTests {
    @Test("exposureDates returns 1 date for ≤7-day window")
    func exposureDatesShort() {
        let todo = coverageTodo(
            id: "exp-1",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-15"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 1)
    }

    @Test("exposureDates returns 2 dates for 8-14 day window")
    func exposureDatesMedium() {
        let todo = coverageTodo(
            id: "exp-2",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-12"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 2)
    }

    @Test("exposureDates returns 3 dates for ≥21-day window")
    func exposureDatesLong() {
        let todo = coverageTodo(
            id: "exp-3",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-30"
        )
        let dates = BriefingScheduler.exposureDates(todo: todo)
        #expect(dates.count == 3)
    }

    @Test("shouldExpose returns true on exposure day")
    func shouldExposeOnDay() {
        let todo = coverageTodo(
            id: "se-1",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-05"
        )
        let exposureDay = coverageDate(2026, 4, 1)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: exposureDay) == true)
    }

    @Test("shouldExpose returns false on non-exposure day")
    func shouldNotExposeOffDay() {
        let todo = coverageTodo(
            id: "se-2",
            windowStart: "2026-04-01",
            windowEnd: "2026-04-05"
        )
        let offDay = coverageDate(2026, 4, 3)
        #expect(BriefingScheduler.shouldExpose(todo: todo, today: offDay) == false)
    }

    @Test("assignBriefingWindow returns nil for invalid dates")
    func nilForInvalidDates() {
        let todo = coverageTodo(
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
        let today = coverageDate(2026, 4, 12)
        // Create 5 todos in the same window
        let todos = (1...5).map { i in
            coverageTodo(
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
        let today = coverageDate(2026, 4, 12)
        let pendingTodo = coverageTodo(
            id: "mix-pending",
            title: "Pending task",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            status: .pending
        )
        let doneTodo = coverageTodo(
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
