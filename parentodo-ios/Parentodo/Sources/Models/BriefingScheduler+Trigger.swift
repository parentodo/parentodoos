import Foundation

// MARK: - Briefing Trigger Context

struct BriefingTriggerRequest {
    let window: BriefingWindow
    let today: Date
    let windowConfig: BriefingWindowConfig
}

extension BriefingScheduler {
    static func triggerTime(
        for window: BriefingWindow,
        today: Date,
        windowConfig: BriefingWindowConfig
    ) -> Date {
        let request = BriefingTriggerRequest(
            window: window,
            today: today,
            windowConfig: windowConfig
        )
        let calendar = Calendar.current
        guard let triggerDay = Self.triggerDay(
            for: request,
            calendar: calendar
        ) else {
            return request.today
        }
        return Self.configuredTime(
            on: triggerDay,
            windowConfig: request.windowConfig,
            fallback: request.today,
            calendar: calendar
        )
    }

    static func triggerDay(
        for request: BriefingTriggerRequest,
        calendar: Calendar
    ) -> Date? {
        switch request.window {
        case .today:
            return request.today
        case .thisWeek:
            let weekday = request.windowConfig.weekday ?? 2
            let (monday, _) = Self.weekBounds(for: request.today, calendar: calendar)
            return Self.weekdayDate(
                weekday: weekday,
                monday: monday,
                fallback: monday,
                calendar: calendar
            )
        case .nextWeek:
            let weekday = request.windowConfig.weekday ?? 6
            let (thisMonday, _) = Self.weekBounds(for: request.today, calendar: calendar)
            guard let nextMonday = calendar.date(
                byAdding: .day,
                value: 7,
                to: thisMonday
            ) else {
                return nil
            }
            return Self.weekdayDate(
                weekday: weekday,
                monday: nextMonday,
                fallback: nextMonday,
                calendar: calendar
            )
        case .withinAMonth:
            let weekday = request.windowConfig.weekday ?? 1
            let (thisMonday, _) = Self.weekBounds(for: request.today, calendar: calendar)
            let offset = weekday == 1 ? 6 : max(0, weekday - 2)
            return calendar.date(
                byAdding: .day,
                value: offset,
                to: thisMonday
            ) ?? request.today
        }
    }

    static func weekdayDate(
        weekday: Int,
        monday: Date,
        fallback: Date,
        calendar: Calendar
    ) -> Date {
        let offset = max(0, weekday - 2)
        return calendar.date(
            byAdding: .day,
            value: offset,
            to: monday
        ) ?? fallback
    }

    static func configuredTime(
        on date: Date,
        windowConfig: BriefingWindowConfig,
        fallback: Date,
        calendar: Calendar
    ) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = windowConfig.hour
        components.minute = windowConfig.minute
        components.second = 0
        return calendar.date(from: components) ?? fallback
    }

    static func weekBounds(
        for date: Date,
        calendar: Calendar
    ) -> (monday: Date, sunday: Date) {
        var components = calendar.dateComponents(
            [.yearForWeekOfYear, .weekOfYear],
            from: date
        )
        components.weekday = 2
        let monday = calendar.date(from: components) ?? date
        let sunday = calendar.date(byAdding: .day, value: 6, to: monday) ?? date
        return (monday, sunday)
    }

    static func rangesOverlap(
        _ lhs: BriefingDateRange,
        _ rhs: BriefingDateRange
    ) -> Bool {
        lhs.start <= rhs.end && lhs.end >= rhs.start
    }

    static func date(from string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        return formatter.date(from: string)
    }
}
