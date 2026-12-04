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
    /// applied, the end by the inclusive-end rule (SR-042). The shift path's anchor replay and restore (SR-095) use it.
    static func window(anchor: Date, rule: ScheduleRule, offset: DateComponents?) -> ResolvedWindow? {
        let baseline = baselineWindow(anchor: anchor, rule: rule)
        guard let offset else { return baseline }
        let calendar = CivilDatePolicy.calendar
        if let portion = rule.windowDuration?.monthPortion {
            guard let baselineStart = CivilDatePolicy.parse(baseline.windowStart),
                  let shiftedMonth = calendar.addingCivilMonths(
                    (offset.year ?? 0) * 12 + (offset.month ?? 0),
                    to: baselineStart
                  ) else { return nil }
            let (portionStart, portionEnd) = ScheduleResolver.resolveMonthPortion(
                portion: portion,
                baseDate: shiftedMonth,
                calendar: calendar
            )
            let dayShift = (offset.day ?? 0) + (offset.weekOfYear ?? 0) * 7
            guard let start = calendar.date(byAdding: .day, value: dayShift, to: portionStart),
                  let end = calendar.date(byAdding: .day, value: dayShift, to: portionEnd) else { return nil }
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
              let end = rule.windowDuration == nil
                ? start
                : offset.applyingAsSingleTodoOffset(toWindowEnd: endBase, shiftedStart: start, calendar: calendar)
        else { return nil }
        return ResolvedWindow(
            windowStart: CivilDatePolicy.format(start),
            windowEnd: CivilDatePolicy.format(end),
            precision: baseline.precision,
            dueAt: baseline.precision == .day ? start : nil
        )
    }

    /// functions/src/restore-window.js restoredGuideWindow (Q-07, SR-095): the window a restore to `status` writes,
    /// or nil to keep the stored one. Only a pending restore of an unpinned Guide Todo whose anchor is known
    /// recomputes. A window that has already ended is returned as is (SR-015). The restore transaction and the
    /// optimistic transition share it.
    static func restoredWindow(todo: Todo, restoringTo status: TodoStatus, anchor: Date?) -> ResolvedWindow? {
        guard status == .pending,
              let anchor,
              let rule = todo.scheduleRule,
              todo.anchorRef != nil,
              todo.shiftIntent?.isPinned != true else { return nil }
        var offset: DateComponents?
        if case .relativeOffset(let components) = todo.shiftIntent ?? .unchanged {
            offset = components
        }
        return window(anchor: anchor, rule: rule, offset: offset)
    }

    /// functions/src/lifecycle-dates.js addCalendarComponents from civil noon, as the server computes the baseline.
    static func addCalendar(_ date: Date, _ components: DateComponents) -> Date {
        let calendar = CivilDatePolicy.calendar
        return calendar.civilDate(byAdding: components, to: calendar.civilNoon(of: date)) ?? date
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
