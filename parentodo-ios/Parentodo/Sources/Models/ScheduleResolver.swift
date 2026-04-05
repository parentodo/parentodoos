import Foundation

// MARK: - ScheduleResolver

/// Pure-function engine that maps (anchor: Date, rule: ScheduleRule) → ResolvedWindow.
/// No side effects, no dependencies — Foundation only.
enum ScheduleResolver {

    // MARK: - Core Resolve

    /// Resolve a ScheduleRule against an anchor date to produce a concrete window.
    ///
    /// Steps:
    /// 1. Apply offset to anchor
    /// 2. Align to target (if present) using Calendar.nextDate
    /// 3. Compute window end from windowDuration
    /// 4. Apply user_delta_days adjustment
    /// 5. Derive precision from windowDuration
    static func resolve(
        anchor: Date,
        rule: ScheduleRule,
        deltaDays: Int = 0,
        firstWeekday: Int = 2
    ) -> ResolvedWindow {
        var cal = Calendar(identifier: rule.calendar)
        cal.firstWeekday = firstWeekday

        // Step 1: offset
        guard let base = cal.date(byAdding: rule.offset, to: anchor) else {
            return fallbackWindow(date: anchor)
        }

        // Step 2: target alignment
        let start: Date
        if let target = rule.target {
            // Search backward from base + 11 months to find target within
            // the academic/calendar year window. This ensures all targets
            // (e.g., Aug–Jun for a school year) resolve to the correct year.
            let searchEnd = cal.date(byAdding: .month, value: 11, to: base)!
            if let aligned = cal.nextDate(
                after: searchEnd,
                matching: target,
                matchingPolicy: .nextTime,
                direction: .backward
            ) {
                start = aligned
            } else {
                start = base
            }
        } else {
            start = base
        }

        // Step 3: window end
        let end: Date
        if let dur = rule.windowDuration {
            end = cal.date(byAdding: dur, to: start) ?? start
        } else {
            end = start
        }

        // Step 4: user_delta_days
        let adjustedStart = cal.date(byAdding: .day, value: deltaDays, to: start) ?? start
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
        windowDuration: DateComponents?,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> Precision {
        guard let dur = windowDuration else { return .day }

        if let years = dur.year, years > 0 { return .year }
        if let months = dur.month, months > 0 { return .month }
        if let weeks = dur.weekOfMonth, weeks > 0 { return .week }
        if let weeks = dur.weekOfYear, weeks > 0 { return .week }

        if let days = dur.day {
            if days == 7 { return .week }
            if days > 0 { return .period }
        }

        return .day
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
