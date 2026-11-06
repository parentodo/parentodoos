import Testing
import Foundation
@testable import Parentodo

@Suite("BriefingDescriptor")
struct BriefingDescriptorTests {
    @Test("empty track2 todos produces empty descriptors")
    func emptyTodosProducesEmptyDescriptors() {
        let today = date(2026, 4, 10)
        let result = BriefingScheduler.descriptors(track2Todos: [], today: today)
        #expect(result.isEmpty)
    }

    @Test("all-done window produces congratulatory descriptor")
    func allDoneWindowProducesCongratulatory() {
        let today = date(2026, 4, 10) // today
        let doneTodo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .done
        )
        let result = BriefingScheduler.descriptors(track2Todos: [doneTodo], today: today)
        // Should produce a congratulatory descriptor (low priority)
        #expect(!result.isEmpty)
        #expect(result.first?.priority == .low)
    }

    @Test("pending window descriptor has medium priority")
    func pendingWindowHasMediumPriority() {
        let today = date(2026, 4, 10)
        let pendingTodo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .pending
        )
        let result = BriefingScheduler.descriptors(track2Todos: [pendingTodo], today: today)
        #expect(result.first?.priority == .medium)
    }

    @Test("descriptor body truncated with +N more suffix when items exceed maxPreviewItems")
    func bodyTruncatedWithSuffix() {
        let today = date(2026, 4, 10)
        // 5 open todos in today window, maxPreviewItems=3 → "+2 more" suffix
        let todos = (1...5).map { i in
            makeTodo(
                id: "t-\(i)",
                title: "Task \(i)",
                taskType: .trueFuzzyWindow,
                windowStart: "2026-04-10",
                windowEnd: "2026-04-10",
                status: .pending
            )
        }
        let config = BriefingDisplayConfig(maxPreviewItems: 3, locale: .current)
        let result = BriefingScheduler.descriptors(track2Todos: todos, today: today, displayConfig: config)
        let body = result.first?.body ?? ""
        #expect(body.contains("+2 more"))
    }

    @Test("descriptor body has no suffix when items <= maxPreviewItems")
    func bodyNoSuffixWhenFewItems() {
        let today = date(2026, 4, 10)
        let todos = (1...2).map { i in
            makeTodo(
                id: "t-\(i)",
                title: "Task \(i)",
                taskType: .trueFuzzyWindow,
                windowStart: "2026-04-10",
                windowEnd: "2026-04-10",
                status: .pending
            )
        }
        let config = BriefingDisplayConfig(maxPreviewItems: 3, locale: .current)
        let result = BriefingScheduler.descriptors(track2Todos: todos, today: today, displayConfig: config)
        let body = result.first?.body ?? ""
        #expect(!body.contains("more"))
    }

    @Test("descriptor identifier contains window rawValue")
    func descriptorIdentifierContainsWindow() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .pending
        )
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(result.first?.identifier.contains("today") == true)
    }

    @Test("descriptor categoryIdentifier is briefingCategory")
    func descriptorCategoryIsBriefing() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .pending
        )
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(result.first?.categoryIdentifier == "briefingCategory")
    }

    @Test("Todo preview briefing is scheduled only once")
    func descriptorIsOneShot() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .pending
        )
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(result.first?.cadence == .once)
        #expect(result.first?.repeats == false)
    }

    @Test("Briefings use the next configured occurrence, not a past trigger", arguments: [
        (BriefingWindow.today, 13, 7, 13, 8),
        (.today, 13, 9, 14, 8),
        (.thisWeek, 13, 8, 13, 9),
        (.thisWeek, 13, 10, 20, 9),
        (.nextWeek, 13, 9, 17, 18),
        (.nextWeek, 17, 19, 24, 18),
        (.withinAMonth, 13, 9, 19, 20),
        (.withinAMonth, 19, 21, 26, 20)
    ])
    func nextBriefingOccurrence(input: (BriefingWindow, Int, Int, Int, Int)) throws {
        let now = date(2026, 4, input.1, hour: input.2)
        let request = BriefingDescriptorRequest(
            track2Todos: [], today: now, briefingConfig: .systemDefault, displayConfig: .default
        )
        let descriptor = BriefingScheduler.notificationDescriptor(
            window: input.0,
            content: BriefingContent(window: input.0, title: "Latest", body: "Todo preview", kind: .regular),
            triggerDate: BriefingScheduler.triggerTime(
                for: input.0, today: request.today, windowConfig: request.briefingConfig.windowConfig(for: input.0)
            ),
            allDone: false
        )
        #expect(descriptor.cadence == .once)
        #expect(descriptor.triggerDate == date(2026, 4, input.3, hour: input.4))
        let components = try #require(descriptor.triggerDateComponents(now: now))
        #expect(components.year == 2026)
        #expect(components.month == 4)
        #expect(components.day == input.3)
        #expect(components.weekday == nil)
    }

    @Test("Briefing one-shot respects configured weekday and quiet hours")
    func briefingConfiguredTime() {
        let now = date(2026, 4, 13, hour: 10)
        let sunday = BriefingWindowConfig(hour: 23, minute: 30, weekday: 1, enabled: true)
        #expect(BriefingScheduler.triggerTime(for: .thisWeek, today: now, windowConfig: sunday) == date(2026, 4, 19, hour: 21))
        let early = BriefingWindowConfig(hour: 6, minute: 0, weekday: nil, enabled: true)
        #expect(BriefingScheduler.triggerTime(for: .today, today: now, windowConfig: early) == date(2026, 4, 14, hour: 7))
    }

    @Test("Briefing one-shot recalculates after its previous trigger and replaces preview content")
    func briefingRecalculation() throws {
        let before = date(2026, 4, 13, hour: 7)
        let after = date(2026, 4, 13, hour: 9)
        let original = makeTodo(title: "Old preview", taskType: .trueFuzzyWindow, windowStart: "2026-04-13", windowEnd: "2026-04-14")
        let updated = makeTodo(title: "Latest preview", taskType: .trueFuzzyWindow, windowStart: "2026-04-13", windowEnd: "2026-04-14")
        let first = try #require(BriefingScheduler.descriptors(track2Todos: [original], today: before).first)
        let next = try #require(BriefingScheduler.descriptors(track2Todos: [updated], today: after).first)
        #expect(first.identifier == next.identifier)
        #expect(first.triggerDate == date(2026, 4, 13, hour: 8))
        #expect(first.triggerDateComponents(now: after) == nil)
        #expect(next.triggerDate == date(2026, 4, 14, hour: 8))
        #expect(next.body.contains("Latest preview"))
        #expect(!next.body.contains("Old preview"))
        #expect(next.cadence == .once)
    }

    @Test("1-task pending produces singular 'task' in title")
    func singularTaskInTitle() {
        let today = date(2026, 4, 10)
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .pending
        )
        let result = BriefingScheduler.descriptors(track2Todos: [todo], today: today)
        #expect(result.first?.title.contains("1 task pending") == true)
    }

    @Test("2-task pending produces plural 'tasks' in title")
    func pluralTasksInTitle() {
        let today = date(2026, 4, 10)
        let todos = (1...2).map { i in
            makeTodo(
                id: "t-\(i)",
                taskType: .trueFuzzyWindow,
                windowStart: "2026-04-10",
                windowEnd: "2026-04-10",
                status: .pending
            )
        }
        let result = BriefingScheduler.descriptors(track2Todos: todos, today: today)
        #expect(result.first?.title.contains("tasks") == true)
    }

}
