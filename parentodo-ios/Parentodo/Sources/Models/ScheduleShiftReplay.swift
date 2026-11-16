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

    private static let alignmentCalendar: Calendar = {
        var calendar = CivilDatePolicy.calendar
        calendar.firstWeekday = 2
        return calendar
    }()

    private static func alignedBase(anchor: Date, rule: ScheduleRule) -> Date {
        let aligned = ScheduleResolver.alignedStart(
            from: addCalendar(anchor, rule.distance),
            target: rule.target,
            calendar: alignmentCalendar
        )
        return alignmentCalendar.date(bySettingHour: 12, minute: 0, second: 0, of: aligned) ?? aligned
    }
}
