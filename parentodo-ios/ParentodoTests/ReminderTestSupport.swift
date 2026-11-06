import Foundation
@testable import Parentodo

// MARK: - Shared helpers for the reminder test files

func makeTodo(
    id: String = "todo-1",
    guideId: String? = "guide-1",
    title: String = "Test Todo",
    taskType: TaskType? = .hardLegalDeadline,
    windowStart: String = "2026-04-01",
    windowEnd: String = "2026-04-30",
    status: TodoStatus = .pending
) -> Todo {
    Todo(
        id: id,
        guideId: guideId,
        title: title,
        scheduleRule: nil,
        sortOrder: 0,
        windowStart: windowStart,
        windowEnd: windowEnd,
        precision: .month,
        dueAt: nil,
        memo: nil,
        status: status,
        completedAt: nil,
        taskType: taskType,
        createdAt: nil
    )
}

/// Build a Date from year/month/day at a given hour (local calendar).
func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
    var c = DateComponents()
    c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = 0; c.second = 0
    return Calendar.current.date(from: c)!
}
