import Foundation

// MARK: - Briefing Windowing Context

struct BriefingDateRange {
    let start: Date
    let end: Date
}

struct BriefingWindowContext {
    let todoRange: BriefingDateRange
    let todayStart: Date
    let thisWeekRange: BriefingDateRange
    let calendar: Calendar
}

struct BriefingWindowCandidate {
    let window: BriefingWindow
    let dateRange: BriefingDateRange
}

extension BriefingScheduler {
    static func todoDateRange(for todo: Todo) -> BriefingDateRange? {
        guard let startDate = Self.date(from: todo.windowStart),
              let endDate = Self.date(from: todo.windowEnd) else {
            return nil
        }
        return BriefingDateRange(start: startDate, end: endDate)
    }

    static func matchingBriefingWindow(
        for context: BriefingWindowContext
    ) -> BriefingWindow? {
        let immediateCandidates = [
            BriefingWindowCandidate(
                window: .today,
                dateRange: BriefingDateRange(
                    start: context.todayStart,
                    end: context.todayStart
                )
            ),
            BriefingWindowCandidate(
                window: .thisWeek,
                dateRange: context.thisWeekRange
            )
        ]
        if let match = immediateCandidates.first(where: {
            Self.rangesOverlap(context.todoRange, $0.dateRange)
        }) {
            return match.window
        }
        return Self.laterBriefingWindow(for: context)
    }

    static func laterBriefingWindow(
        for context: BriefingWindowContext
    ) -> BriefingWindow? {
        let calendar = context.calendar
        guard let nextMonday = calendar.date(
            byAdding: .day,
            value: 7,
            to: context.thisWeekRange.start
        ).map(calendar.startOfDay(for:)),
        let nextSunday = calendar.date(
            byAdding: .day,
            value: 6,
            to: nextMonday
        ).map(calendar.startOfDay(for:)) else {
            return nil
        }

        let nextWeekRange = BriefingDateRange(
            start: nextMonday,
            end: nextSunday
        )
        if Self.rangesOverlap(context.todoRange, nextWeekRange) {
            return .nextWeek
        }
        return Self.withinAMonthWindow(for: context)
    }

    static func withinAMonthWindow(
        for context: BriefingWindowContext
    ) -> BriefingWindow? {
        guard let thirtyDaysOut = context.calendar.date(
            byAdding: .day,
            value: 30,
            to: context.todayStart
        ) else {
            return nil
        }

        let horizon = BriefingDateRange(
            start: context.todayStart,
            end: thirtyDaysOut
        )
        return Self.rangesOverlap(context.todoRange, horizon) ? .withinAMonth : nil
    }
}
