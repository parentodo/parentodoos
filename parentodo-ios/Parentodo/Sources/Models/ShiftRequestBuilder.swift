import Foundation

/// The date values the schedule sheet previews and the offset it applies. The ViewModel asks for a value;
/// the arithmetic stays here so a screen never does date math.
enum ShiftRequestBuilder {
    static func applying(_ offset: DateComponents, to date: Date, calendar: Calendar) -> Date? {
        offset.applyingAsSingleTodoOffset(to: date, calendar: calendar)
    }

    static func shiftedWindowEnd(
        _ offset: DateComponents,
        currentEnd: Date,
        shiftedStart: Date,
        calendar: Calendar
    ) -> Date? {
        offset.applyingAsSingleTodoOffset(
            toWindowEnd: currentEnd,
            shiftedStart: shiftedStart,
            calendar: calendar
        )
    }

    /// SR-075: a Custom window's end after moving its start. The stored window decides, not the day span.
    static func customWindowEnd(start todo: Todo, newStart: Date) -> String? {
        try? ScheduleShiftService.customWindowEnd(
            start: todo.windowStart,
            end: todo.windowEnd,
            newStart: newStart.isoDateString
        )
    }

    static func totalDays(from start: Date, to end: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    static func offset(from todo: Todo, to targetDate: Date) throws -> DateComponents {
        DateComponents(day: try ScheduleShiftService.daysBetween(todo.windowStart, targetDate.isoDateString))
    }

    static func dayCount(windowStartOf todo: Todo, targetDate: Date?) throws -> Int {
        let target = targetDate?.isoDateString ?? todo.windowStart
        return try ScheduleShiftService.daysBetween(todo.windowStart, target)
    }
}
