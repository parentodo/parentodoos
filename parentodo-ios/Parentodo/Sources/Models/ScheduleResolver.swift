import Foundation

// MARK: - ScheduleResolver

/// Pure-function engine that maps (anchor: Date, rule: ScheduleRule) → ResolvedWindow.
/// No side effects, no dependencies — Foundation only.
enum ScheduleResolver {
    // MARK: - Core Resolve

    /// Resolve a ScheduleRule against an anchor date to produce a concrete window.
    static func resolve(
        anchor: Date,
        rule: ScheduleRule,
        deltaDays: Int = 0,
        firstWeekday: Int = 2,
        timeZone: TimeZone = .current
    ) -> ResolvedWindow {
        let request = ScheduleResolutionRequest(
            anchor: anchor,
            rule: rule,
            deltaDays: deltaDays,
            firstWeekday: firstWeekday,
            timeZone: timeZone
        )
        let context = ScheduleResolutionContext(request: request)
        let civilAnchor = context.calendar.civilNoon(of: context.request.anchor)

        guard let baseDate = context.calendar.civilDate(
            byAdding: context.request.rule.distance,
            to: civilAnchor
        ) else {
            return Self.fallbackWindow(date: context.request.anchor, timeZone: context.calendar.timeZone)
        }

        let startDate = Self.alignedStart(
            from: baseDate,
            target: context.request.rule.target,
            calendar: context.calendar
        )
        let unshiftedRange = Self.resolveDateRange(
            from: startDate,
            windowDuration: context.request.rule.windowDuration,
            calendar: context.calendar
        )
        let shiftedRange = Self.shiftedDateRange(
            unshiftedRange,
            by: context.request.deltaDays,
            calendar: context.calendar
        )

        return Self.resolvedWindow(
            from: shiftedRange,
            windowDuration: context.request.rule.windowDuration,
            calendar: context.calendar
        )
    }
    /// Resolves a Todo window from its schedule source when available, otherwise
    /// returns its canonical cached window with a diagnostic for presentation.
    /// Completion occurrence is intentionally not an input to schedule resolution.
    static func resolveWindow(todo: Todo, anchor: Date?) -> WindowResolution {
        if let rule = todo.scheduleRule, let anchor {
            let base = resolve(anchor: anchor, rule: rule)
            return WindowResolution(window: applyingShiftIntent(todo.shiftIntent, to: base), diagnostic: nil)
        }

        let diagnostic: WindowResolutionDiagnostic = todo.scheduleRule == nil
            ? .missingScheduleSource
            : .missingAnchor
        guard let cachedWindow = canonicalCachedWindow(for: todo) else {
            return WindowResolution(
                window: fallbackWindow(civilDate: "1970-01-01"),
                diagnostic: .malformedCachedWindow
            )
        }
        return WindowResolution(window: cachedWindow, diagnostic: diagnostic)
    }

    private static func canonicalCachedWindow(for todo: Todo) -> ResolvedWindow? {
        guard CivilDatePolicy.isCanonical(todo.windowStart),
              CivilDatePolicy.isCanonical(todo.windowEnd),
              todo.windowStart <= todo.windowEnd else {
            return nil
        }
        return ResolvedWindow(
            windowStart: todo.windowStart,
            windowEnd: todo.windowEnd,
            precision: todo.precision,
            dueAt: todo.precision == .day ? CivilDatePolicy.parse(todo.windowStart) : nil
        )
    }

    private static func applyingShiftIntent(
        _ intent: ShiftIntent?,
        to window: ResolvedWindow
    ) -> ResolvedWindow {
        switch intent {
        case nil, .some(.unchanged):
            return window
        case .some(.pinned(let start, let end, let precision)):
            guard CivilDatePolicy.isCanonical(start),
                  CivilDatePolicy.isCanonical(end),
                  start <= end else {
                return window
            }
            return ResolvedWindow(
                windowStart: start,
                windowEnd: end,
                precision: precision,
                dueAt: precision == .day ? CivilDatePolicy.parse(start) : nil
            )
        case .some(.relativeOffset(let offset)):
            guard let start = CivilDatePolicy.parse(window.windowStart),
                  let end = CivilDatePolicy.parse(window.windowEnd),
                  let shiftedStart = offset.applyingAsSingleTodoOffset(
                    to: start,
                    calendar: CivilDatePolicy.calendar
                  ),
                  let shiftedEnd = offset.applyingAsSingleTodoOffset(
                    toWindowEnd: end,
                    shiftedStart: shiftedStart,
                    calendar: CivilDatePolicy.calendar
                  ) else {
                return window
            }
            return ResolvedWindow(
                windowStart: CivilDatePolicy.format(shiftedStart),
                windowEnd: CivilDatePolicy.format(shiftedEnd),
                precision: window.precision,
                dueAt: window.precision == .day ? shiftedStart : nil
            )
        }
    }

    // MARK: - Anchor Resolution

    /// Determine the anchor date for a todo set based on anchor type and member data.
    static func resolveAnchorDate(
        anchorType: AnchorType,
        birthDate: Date,
        isBorn: Bool,
        schoolSystem: SchoolSystem? = nil,
        schoolEntryYearOverride: Int? = nil
    ) -> Date {
        switch anchorType {
        case .birthDate:
            return birthDate

        case .dueDate:
            // For pregnant members, birthDate stores the due date
            return birthDate

        case .schoolEntryDate:
            if let override = schoolEntryYearOverride {
                let sys = schoolSystem ?? SchoolSystem.koreanElementary
                return Self.makeSchoolEntryDate(
                    year: override,
                    month: sys.entryMonth,
                    day: sys.entryDay
                )
            }
            let sys = schoolSystem ?? SchoolSystem.koreanElementary
            return Self.resolveSchoolEntryDate(birthDate: birthDate, schoolSystem: sys)

        case .weddingDate:
            // Phase 2 schema-only anchor kind. Callers pass the selected anchor date through this slot.
            return birthDate
        }
    }

    // MARK: - School Entry Resolution

    /// Calculate school entry date from birth date using the school system's rules.
    /// e.g., Korean elementary: birthYear + 7, March 1
    ///       Japanese middle school: birthYear + 13, April 1
    ///       US California: birthYear + 5, September 1 (approx)
    static func resolveSchoolEntryDate(
        birthDate: Date,
        schoolSystem: SchoolSystem = SchoolSystem.koreanElementary
    ) -> Date {
        let cal = Calendar(identifier: .gregorian)
        let birthYear = cal.component(.year, from: birthDate)
        let entryYear = birthYear + schoolSystem.birthYearOffset
        return Self.makeSchoolEntryDate(
            year: entryYear,
            month: schoolSystem.entryMonth,
            day: schoolSystem.entryDay
        )
    }

    // MARK: - Precision Derivation

    /// Derive precision from windowDuration.
    /// nil duration = exact day. Otherwise based on the dominant component.
    static func derivePrecision(
        windowDuration: WindowDuration?,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> Precision {
        guard let wd = windowDuration else { return .day }

        switch wd {
        case .portion:
            return .monthPortion
        case .components(let dur):
            if (dur.year ?? 0) > 0 { return .year }
            if (dur.month ?? 0) > 0 { return .month }

            let weeks = max(dur.weekOfMonth ?? 0, dur.weekOfYear ?? 0)
            let days = dur.day ?? 0
            if weeks > 0 || days == 7 { return .week }
            return days > 0 ? .period : .day
        }
    }

    // MARK: - Month Portion Resolution

    /// Resolve a month portion to concrete start/end dates.
    /// - early: 1st–10th
    /// - mid: 11th–20th
    /// - late: 21st–last day of month (handles 28/29/30/31)
    static func resolveMonthPortion(
        portion: MonthPortion,
        baseDate: Date,
        calendar: Calendar
    ) -> (start: Date, end: Date) {
        let year = calendar.component(.year, from: baseDate)
        let month = calendar.component(.month, from: baseDate)

        let startDay: Int
        let endDay: Int

        switch portion {
        case .early:
            startDay = 1
            endDay = 10
        case .mid:
            startDay = 11
            endDay = 20
        case .late:
            startDay = 21
            let range = calendar.range(of: .day, in: .month, for: baseDate)
            endDay = range?.upperBound.advanced(by: -1) ?? 28
        }

        var startComps = DateComponents()
        startComps.year = year; startComps.month = month; startComps.day = startDay
        var endComps = DateComponents()
        endComps.year = year; endComps.month = month; endComps.day = endDay

        let start = calendar.date(from: startComps) ?? baseDate
        let end = calendar.date(from: endComps) ?? baseDate
        return (start, end)
    }

    /// A fresh calendar per read: a stored one keeps the zone it was created in after the system zone changes.
    static var gregorianCalendar: Calendar { Calendar(identifier: .gregorian) }
}

extension Calendar {
    // DST gaps remove late-evening wall times (America/Nuuk skips 23:00-00:00 on its spring change).
    func civilNoon(of date: Date) -> Date {
        self.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
    }
}

// MARK: - Date ISO String Extension

extension Date {
    /// Format as "YYYY-MM-DD" civil date string in the device time zone (gregorian).
    var isoDateString: String {
        isoDateString(in: .current)
    }

    /// Format as "YYYY-MM-DD" civil date string in `timeZone` (gregorian).
    func isoDateString(in timeZone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: self)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Parse a "YYYY-MM-DD" civil date string into a Date (noon, gregorian).
    static func fromISODateString(_ string: String) -> Date? {
        let parts = string.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12 // noon to avoid timezone edge issues
        return ScheduleResolver.gregorianCalendar.date(from: components)
    }
}
