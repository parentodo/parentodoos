import Foundation

// MARK: - ScheduleResolver

/// Pure-function engine that maps (anchor: Date, rule: ScheduleRule) → ResolvedWindow.
/// No side effects, no dependencies — Foundation only.
enum ScheduleResolver {

    // MARK: - Core Resolve

    /// Resolve a ScheduleRule against an anchor date to produce a concrete window.
    ///
    /// Steps:
    /// 1. Apply distance to anchor → base date
    /// 2. Align to target (if present) using Calendar.nextDate
    /// 3. Compute window end from windowDuration
    /// 4. Apply relative day offset supplied by ShiftIntent projection
    /// 5. Derive precision from windowDuration
    static func resolve(
        anchor: Date,
        rule: ScheduleRule,
        deltaDays: Int = 0,
        firstWeekday: Int = 2
    ) -> ResolvedWindow {
        var cal = Calendar(identifier: rule.calendar)
        cal.firstWeekday = firstWeekday

        // Step 1: distance
        guard let base = cal.date(byAdding: rule.distance, to: anchor) else {
            return fallbackWindow(date: anchor)
        }

        // Step 2: target alignment
        let start: Date
        if let target = rule.target {
            // Forward search from base - 1 day.
            // With per-item distance (month precision), base is already in the
            // correct month — forward search finds the target day/week within it.
            let dayBefore = cal.date(byAdding: .day, value: -1, to: base) ?? base
            if let aligned = cal.nextDate(
                after: dayBefore,
                matching: target,
                matchingPolicy: .nextTime
            ) {
                start = aligned
            } else {
                start = base
            }
        } else {
            start = base
        }

        // Step 3: window start/end (portion overrides start)
        let windowStart: Date
        let end: Date
        if let wd = rule.windowDuration {
            switch wd {
            case .components(let dur):
                windowStart = start
                end = cal.date(byAdding: dur, to: start) ?? start
            case .portion(let portion):
                let (pStart, pEnd) = resolveMonthPortion(
                    portion: portion, baseDate: start, calendar: cal
                )
                windowStart = pStart
                end = pEnd
            }
        } else {
            windowStart = start
            end = start
        }

        // Step 4: relative day offset
        let adjustedStart = cal.date(byAdding: .day, value: deltaDays, to: windowStart) ?? windowStart
        let adjustedEnd = cal.date(byAdding: .day, value: deltaDays, to: end) ?? end

        // Step 5: precision
        let precision = derivePrecision(windowDuration: rule.windowDuration, calendar: cal)
        let dueAt = (precision == .day) ? adjustedStart : nil

        return ResolvedWindow(
            windowStart: adjustedStart.isoDateString,
            windowEnd: adjustedEnd.isoDateString,
            precision: precision,
            dueAt: dueAt
        )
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
                return makeSchoolEntryDate(year: override, month: sys.entryMonth, day: sys.entryDay)
            }
            let sys = schoolSystem ?? SchoolSystem.koreanElementary
            return resolveSchoolEntryDate(birthDate: birthDate, schoolSystem: sys)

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
        return makeSchoolEntryDate(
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

    // MARK: - Private Helpers

    static let gregorianCalendar = Calendar(identifier: .gregorian)

    private static func makeSchoolEntryDate(year: Int, month: Int = 3, day: Int = 1) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return gregorianCalendar.date(from: components) ?? Date()
    }

    private static func fallbackWindow(date: Date) -> ResolvedWindow {
        let dateStr = date.isoDateString
        return ResolvedWindow(
            windowStart: dateStr,
            windowEnd: dateStr,
            precision: .day,
            dueAt: date
        )
    }
}

// MARK: - Date ISO String Extension

extension Date {
    /// Format as "YYYY-MM-DD" civil date string (timezone-independent, gregorian).
    var isoDateString: String {
        let cal = ScheduleResolver.gregorianCalendar
        let y = cal.component(.year, from: self)
        let m = cal.component(.month, from: self)
        let d = cal.component(.day, from: self)
        return String(format: "%04d-%02d-%02d", y, m, d)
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
