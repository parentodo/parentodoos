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

    /// functions/src/lifecycle-dates.js resolveWindow(anchor, rule, offset): the baseline with a stored relativeOffset
    /// applied, the end by the inclusive-end rule (SR-042). Restore (SR-095) uses it. The shift path keeps its own copy,
    /// DataModelSchedulePolicy.swift shiftWindowFromAnchor, until that file's formal sync is re-run.
    static func window(anchor: Date, rule: ScheduleRule, offset: DateComponents?) -> ResolvedWindow? {
        let baseline = baselineWindow(anchor: anchor, rule: rule)
        guard let offset else { return baseline }
        let calendar = CivilDatePolicy.calendar
        if let portion = rule.windowDuration?.monthPortion {
            guard let baselineStart = CivilDatePolicy.parse(baseline.windowStart),
                  let shiftedMonth = calendar.date(
                    byAdding: DateComponents(year: offset.year, month: offset.month),
                    to: baselineStart
                  ) else { return nil }
            let (portionStart, portionEnd) = ScheduleResolver.resolveMonthPortion(
                portion: portion,
                baseDate: shiftedMonth,
                calendar: calendar
            )
            let dayShift = DateComponents(day: (offset.day ?? 0) + (offset.weekOfYear ?? 0) * 7)
            guard let start = calendar.date(byAdding: dayShift, to: portionStart),
                  let end = calendar.date(byAdding: dayShift, to: portionEnd) else { return nil }
            return ResolvedWindow(
                windowStart: CivilDatePolicy.format(start),
                windowEnd: CivilDatePolicy.format(end),
                precision: .monthPortion,
                dueAt: nil
            )
        }
        guard let startBase = CivilDatePolicy.parse(baseline.windowStart),
              let endBase = CivilDatePolicy.parse(baseline.windowEnd),
              let start = offset.applyingAsSingleTodoOffset(to: startBase, calendar: calendar),
              let end = offset.applyingAsSingleTodoOffset(toWindowEnd: endBase, shiftedStart: start, calendar: calendar)
        else { return nil }
        return ResolvedWindow(
            windowStart: CivilDatePolicy.format(start),
            windowEnd: CivilDatePolicy.format(end),
            precision: baseline.precision,
            dueAt: baseline.precision == .day ? start : nil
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
