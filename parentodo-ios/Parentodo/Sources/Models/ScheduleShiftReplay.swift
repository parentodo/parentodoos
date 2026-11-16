import Foundation

/// UTC mirror of functions/src/lifecycle-dates.js resolveWindow for the shift path.
/// ScheduleResolver keeps the device calendar for display; this mirror must match the server.
enum ScheduleShiftReplay {
    static func baselineWindow(anchor: Date, rule: ScheduleRule) -> ResolvedWindow {
        let base = alignedBase(anchor: anchor, rule: rule)
        let precision = ScheduleResolver.derivePrecision(windowDuration: rule.windowDuration)
        if let portion = rule.windowDuration?.monthPortion {
            let (start, end) = ScheduleResolver.resolveMonthPortion(
                portion: portion,
                baseDate: base,
                calendar: CivilDatePolicy.calendar
            )
            return ResolvedWindow(
                windowStart: CivilDatePolicy.format(start),
                windowEnd: CivilDatePolicy.format(end),
                precision: .monthPortion,
                dueAt: nil
            )
        }
        let end = rule.windowDuration?.dateComponents.map {
            ScheduleResolver.lastCoveredDay(
                start: base,
                pastEnd: addCalendar(base, $0),
                calendar: CivilDatePolicy.calendar
            )
        } ?? base
        return ResolvedWindow(
            windowStart: CivilDatePolicy.format(base),
            windowEnd: CivilDatePolicy.format(end),
            precision: precision,
            dueAt: precision == .day ? base : nil
        )
    }

    static func addCalendar(_ date: Date, _ components: DateComponents) -> Date {
        let calendar = CivilDatePolicy.calendar
        let year = calendar.component(.year, from: date) + (components.year ?? 0)
        let monthIndex = calendar.component(.month, from: date) - 1 + (components.month ?? 0)
        let day = calendar.component(.day, from: date)
        guard let first = calendar.date(from: DateComponents(
            year: year,
            month: monthIndex + 1,
            day: 1,
            hour: 12
        )) else { return date }
        let lastDay = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
        let clamped = min(day, lastDay)
        guard let clampedDate = calendar.date(byAdding: .day, value: clamped - 1, to: first) else {
            return first
        }
        let extra = (components.weekOfYear ?? 0) * 7
            + (components.weekOfMonth ?? 0) * 7
            + (components.day ?? 0)
        return calendar.date(byAdding: .day, value: extra, to: clampedDate) ?? clampedDate
    }

    private static func alignedBase(anchor: Date, rule: ScheduleRule) -> Date {
        let base = addCalendar(anchor, rule.distance)
        guard let target = rule.target else { return base }
        let weekOfMonth = target.weekOfMonth ?? 0
        if weekOfMonth > 0 { return nextWeekOfMonthStart(base, weekOfMonth) }
        let month = target.month ?? 0
        let day = target.day ?? 0
        if month > 0 || day > 0 { return nextMatchingDay(base, day: day, month: month) }
        return base
    }

    /// Mirrors ScheduleResolver's Calendar.nextDate(matching:) alignment: the first matching day on or
    /// after the base. A day the month lacks matches the next month's 1st.
    private static func nextMatchingDay(_ base: Date, day: Int, month: Int) -> Date {
        let calendar = CivilDatePolicy.calendar
        for first in (-1..<30).compactMap({ monthStart(base, offset: $0) })
        where month == 0 || calendar.component(.month, from: first) == month {
            if let candidate = matchingDay(day, inMonthStarting: first), candidate >= base { return candidate }
        }
        return base
    }

    private static func matchingDay(_ day: Int, inMonthStarting first: Date) -> Date? {
        guard day > 0 else { return first }
        let calendar = CivilDatePolicy.calendar
        let lastDay = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
        return day <= lastDay
            ? calendar.date(byAdding: .day, value: day - 1, to: first)
            : calendar.date(byAdding: .month, value: 1, to: first)
    }

    /// Week 1 starts on the 1st; later weeks start on Monday, the resolver's firstWeekday.
    private static func nextWeekOfMonthStart(_ base: Date, _ weekOfMonth: Int) -> Date {
        let calendar = CivilDatePolicy.calendar
        for offset in 0..<24 {
            guard let first = monthStart(base, offset: offset) else { return base }
            let weekday = calendar.component(.weekday, from: first)
            let firstMonday = 1 + ((9 - weekday) % 7 == 0 ? 7 : (9 - weekday) % 7)
            let startDay = weekOfMonth == 1 ? 1 : firstMonday + (weekOfMonth - 2) * 7
            guard let start = calendar.date(byAdding: .day, value: startDay - 1, to: first) else { return base }
            if calendar.component(.month, from: start) == calendar.component(.month, from: first), start >= base {
                return start
            }
        }
        return base
    }

    private static func monthStart(_ date: Date, offset: Int) -> Date? {
        let calendar = CivilDatePolicy.calendar
        guard let first = calendar.date(from: DateComponents(
            year: calendar.component(.year, from: date),
            month: calendar.component(.month, from: date),
            day: 1,
            hour: 12
        )) else { return nil }
        return calendar.date(byAdding: .month, value: offset, to: first)
    }
}
