import Foundation
import Testing
@testable import Parentodo

private func notificationAuditTodo(
    id: String = "audit",
    type: TaskType = .calendarMonthAnchor,
    start: String = "2026-04-01",
    end: String = "2026-04-30"
) -> Todo {
    Todo(
        id: id, guideId: "guide", title: "Audit todo", sortOrder: 0,
        windowStart: start, windowEnd: end, precision: .month,
        dueAt: nil, memo: nil, status: .pending, completedAt: nil,
        taskType: type, createdAt: nil
    )
}

@Suite("Notification calendar and cadence regressions")
struct NotificationAuditRegressionTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    @Test("Month promotion uses the target month with next-day morning grace", arguments: [
        ("2026-01-28", false),
        ("2026-03-31", false),
        ("2026-04-22", false),
        ("2026-04-23", true),
        ("2026-04-30", true),
        ("2026-05-01", true),
        ("2026-05-02", false)
    ])
    func targetMonth(input: (String, Bool)) throws {
        let today = try #require(NotificationCivilDate.parse(input.0, timeZone: calendar.timeZone))
        let result = PromotionEngine.checkAutoPromotion(
            todo: notificationAuditTodo(), today: today, calendar: calendar
        )
        #expect((result != nil) == input.1)
    }

    @Test("Month promotion handles leap month, expired window and next year")
    func leapMonthAndYearBoundary() throws {
        for (start, end, today, expected) in [
            ("2028-02-01", "2028-02-29", "2028-02-22", true),
            ("2025-12-01", "2025-12-31", "2026-01-28", false),
            ("2027-01-01", "2027-01-31", "2026-12-31", false),
            ("2026-04-30", "2026-04-01", "2026-04-25", false)
        ] {
            let todo = notificationAuditTodo(start: start, end: end)
            let date = try #require(NotificationCivilDate.parse(today, timeZone: calendar.timeZone))
            #expect((PromotionEngine.checkAutoPromotion(todo: todo, today: date, calendar: calendar) != nil) == expected)
        }
    }

    @Test("Civil dates reject malformed or normalized input", arguments: [
        "2026-4-3", "2026-02-30", "2026-04-30junk", "２０２６-04-30", "not-a-date"
    ])
    func strictCivilDate(value: String) {
        #expect(NotificationCivilDate.parse(value) == nil)
        let todo = notificationAuditTodo(type: .hardLegalDeadline, end: value)
        #expect(HardLegalScheduler.schedule(for: todo, now: Date(), calendar: calendar).isEmpty)
    }

    @Test("Gregorian wire dates do not become Buddhist years")
    func buddhistCalendar() throws {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.locale = Locale(identifier: "th_TH")
        buddhist.timeZone = calendar.timeZone
        let now = try #require(NotificationCivilDate.parse("2026-04-01", timeZone: calendar.timeZone))
        let requests = HardLegalScheduler.schedule(
            for: notificationAuditTodo(type: .hardLegalDeadline), now: now, calendar: buddhist
        )
        #expect(requests.count == 4)
        let deadline = try #require(requests.first { $0.userInfo["alertType"] == "t0" })
        #expect(deadline.identifier == "audit_t0_2026-04-30")
        #expect(calendar.component(.year, from: deadline.triggerDate) == 2026)
        #expect(calendar.component(.day, from: deadline.triggerDate) == 30)
        #expect(PromotionEngine.checkAutoPromotion(todo: notificationAuditTodo(), today: now, calendar: buddhist) == nil)
    }

    @Test("A batched daily habit stays daily and keeps one aggregate identity")
    func batchCadenceAndIdentity() throws {
        let now = try #require(NotificationCivilDate.parse("2026-04-01", timeZone: calendar.timeZone))
        let todos = (1...3).map { notificationAuditTodo(id: "habit\($0)", type: .dailyRecurringHabit) }
        let batch = try #require(DailyHabitScheduler.batchedInitialDescriptor(for: todos, now: now, calendar: calendar))
        let reversed = try #require(DailyHabitScheduler.batchedInitialDescriptor(for: todos.reversed(), now: now, calendar: calendar))
        #expect(batch.identifier == "batch_daily_habits")
        #expect(batch.identifier == reversed.identifier)
        #expect(batch.cadence == .daily)
        let components = try #require(batch.triggerDateComponents(now: now, calendar: calendar))
        #expect(components.hour == 9)
        #expect(components.weekday == nil)
        #expect(components.year == nil)
    }

    @Test("Cadence wins over misleading identifiers")
    func identifierDoesNotDetermineCadence() throws {
        let now = Date()
        for (cadence, identifier, weekly) in [
            (NotificationCadence.daily, "unrelated-id", false),
            (.weekly, "habit_initial_daily", true),
            (.once, "briefing_today_repeating", false)
        ] {
            let descriptor = NotificationDescriptor(
                identifier: identifier, title: "T", body: "B", triggerDate: now.addingTimeInterval(60),
                cadence: cadence, priority: .medium, categoryIdentifier: "category", userInfo: [:]
            )
            let components = try #require(descriptor.triggerDateComponents(now: now, calendar: calendar))
            #expect((components.weekday != nil) == weekly)
            #expect((components.year != nil) == (cadence == .once))
            #expect(components.timeZone == nil)
        }
    }

    @Test("Actual fixed scheduler modes cannot fill 64 slots")
    func fixedRequestBound() {
        for count in 0...100 {
            let todos = (0..<count).map { notificationAuditTodo(id: "habit\($0)", type: .dailyRecurringHabit) }
            #expect(DailyHabitScheduler.initialDescriptors(for: todos, now: Date()).count <= 2)
        }
        #expect(BriefingWindow.allCases.count == 4)
        #expect(2 + BriefingWindow.allCases.count < SlotAllocator.totalSlots)
    }
}
