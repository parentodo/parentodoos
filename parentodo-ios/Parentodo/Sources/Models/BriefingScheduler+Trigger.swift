import Foundation

extension BriefingScheduler {
    static func triggerTime(
        for window: BriefingWindow,
        today: Date,
        windowConfig: BriefingWindowConfig
    ) -> Date {
        var config = windowConfig
        config.clampToQuietHours()
        var components = DateComponents()
        components.hour = config.hour
        components.minute = config.minute
        components.second = 0
        switch window {
        case .today:
            break
        case .thisWeek:
            components.weekday = config.weekday ?? 2
        case .nextWeek:
            components.weekday = config.weekday ?? 6
        case .withinAMonth:
            components.weekday = config.weekday ?? 1
        }
        return Calendar.current.nextDate(
            after: today,
            matching: components,
            matchingPolicy: .nextTime
        ) ?? today
    }

    static func weekBounds(
        for date: Date,
        calendar: Calendar
    ) -> (monday: Date, sunday: Date) {
        // The briefing week is Monday to Sunday regardless of the locale's first weekday.
        let start = calendar.startOfDay(for: date)
        let daysSinceMonday = (calendar.component(.weekday, from: start) + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: start) ?? date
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
        NotificationCivilDate.parse(string)
    }
}
