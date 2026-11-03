import Foundation
import Testing
@testable import Parentodo

private func promotedTodo(
    type: TaskType = .trueFuzzyWindow,
    status: TodoStatus = .pending,
    start: String = "2026-03-07",
    end: String = "2026-03-09"
) -> Todo {
    Todo(
        id: "promoted-todo", guideId: "guide", title: "Review task",
        subjectMemberIdOverride: nil, scheduleRule: nil, sortOrder: 0,
        windowStart: start, windowEnd: end, precision: .month, dueAt: nil,
        memo: nil, status: status, completedAt: nil, taskType: type, createdAt: nil
    )
}

private func promotion(at date: Date, id: String = "promoted-todo", trigger: PromotionTrigger = .auto) -> PromotionResult {
    PromotionResult(todoId: id, fromTrack: .track2Briefing, toTrack: .track1Individual, trigger: trigger, timestamp: date)
}

@Suite("Promoted Todo scheduler")
struct PromotedTodoSchedulerTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    @Test("All auto-promoted types retain their metadata")
    func metadata() throws {
        for type in [TaskType.preEventCountdown, .trueFuzzyWindow, .calendarMonthAnchor] {
            let todo = promotedTodo(type: type)
            let result = try #require(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: date(7, 8)), calendar: calendar).first)
            #expect(result.identifier == "promoted-todo_promoted_2026-03-07")
            #expect(result.triggerDate == date(7, 9))
            #expect(result.categoryIdentifier == "promotedIndividualCategory")
            #expect(result.priority == .high)
            #expect(!result.repeats)
            #expect(result.userInfo == ["todoId": todo.id, "track": "track1_individual", "taskType": type.rawValue, "alertType": "promoted"])
        }
    }

    @Test("Future 9 AM and inclusive grace boundary across daylight saving")
    func boundaries() throws {
        let todo = promotedTodo()
        for (now, expected) in [
            (date(7, 8, 59), date(7, 9)),
            (date(7, 9), date(8, 9)),
            (date(8, 10), date(9, 9)),
            (date(9, 18), date(10, 9)),
            (date(10, 8, 59), date(10, 9))
        ] {
            let result = try #require(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: now), calendar: calendar).first)
            #expect(result.triggerDate == expected)
        }
        #expect(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: date(10, 9)), calendar: calendar).isEmpty)
        #expect(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: date(20, 9)), calendar: calendar).isEmpty)
        let future = promotedTodo(start: "2026-03-09", end: "2026-03-10")
        #expect(PromotedTodoScheduler.schedule(for: future, promotion: promotion(at: date(7, 8)), calendar: calendar).first?.triggerDate == date(9, 9))
    }

    @Test("Invalid inputs never create requests")
    func invalidInputs() {
        let now = date(7, 8)
        for todo in [
            promotedTodo(type: .annualCalendarEvent),
            promotedTodo(status: .done),
            promotedTodo(start: "2026-02-30"),
            promotedTodo(start: "2026-03-10", end: "2026-03-09")
        ] {
            #expect(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: now), calendar: calendar).isEmpty)
        }
        let todo = promotedTodo()
        #expect(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: now, id: "other"), calendar: calendar).isEmpty)
        #expect(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: now, trigger: .manual), calendar: calendar).isEmpty)
    }

    @Test("Gregorian wire dates and identifier use the injected calendar's time zone")
    func buddhistCalendarUsesGregorianWireDates() throws {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        let result = try #require(PromotedTodoScheduler.schedule(
            for: promotedTodo(), promotion: promotion(at: date(7, 8)), calendar: buddhist
        ).first)
        #expect(result.triggerDate == date(7, 9))
        #expect(result.identifier == "promoted-todo_promoted_2026-03-07")
    }

    @Test("Repeated evaluation for the same fire day is stable")
    func stable() throws {
        let todo = promotedTodo()
        let first = try #require(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: date(7, 7)), calendar: calendar).first)
        let second = try #require(PromotedTodoScheduler.schedule(for: todo, promotion: promotion(at: date(7, 8)), calendar: calendar).first)
        #expect(first.identifier == second.identifier)
        #expect(first.triggerDate == second.triggerDate)
        #expect(first.title == second.title)
        #expect(first.body == second.body)
    }
}
