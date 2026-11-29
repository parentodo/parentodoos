import Foundation

// MARK: - Schedule Resolution Context

struct ScheduleResolutionRequest {
    let anchor: Date
    let rule: ScheduleRule
    let deltaDays: Int
    let firstWeekday: Int
    let timeZone: TimeZone
}

struct ScheduleResolutionContext {
    let request: ScheduleResolutionRequest
    let calendar: Calendar

    init(request: ScheduleResolutionRequest) {
        var calendar = Calendar(identifier: request.rule.calendar)
        calendar.firstWeekday = request.firstWeekday
        calendar.timeZone = request.timeZone

        self.request = request
        self.calendar = calendar
    }
}

struct ScheduleDateRange {
    let start: Date
    let end: Date
}
enum WindowResolutionDiagnostic: Equatable, Sendable {
    case missingScheduleSource
    case missingAnchor
    case malformedCachedWindow
}

struct WindowResolution: Equatable, Sendable {
    let window: ResolvedWindow
    let diagnostic: WindowResolutionDiagnostic?
}

extension ScheduleResolver {
    static func alignedStart(
        from baseDate: Date,
        target: DateComponents?,
        calendar: Calendar
    ) -> Date {
        guard let target else { return baseDate }

        let dayBefore = calendar.date(byAdding: .day, value: -1, to: baseDate) ?? baseDate
        return calendar.nextDate(
            after: dayBefore,
            matching: target,
            matchingPolicy: .nextTime
        ) ?? baseDate
    }

    static func resolveDateRange(
        from startDate: Date,
        windowDuration: WindowDuration?,
        calendar: Calendar
    ) -> ScheduleDateRange {
        guard let windowDuration else {
            return ScheduleDateRange(start: startDate, end: startDate)
        }

        switch windowDuration {
        case .components(let duration):
            let pastEnd = calendar.civilDate(byAdding: duration, to: startDate) ?? startDate
            let endDate = Self.lastCoveredDay(start: startDate, pastEnd: pastEnd, calendar: calendar)
            return ScheduleDateRange(start: startDate, end: endDate)
        case .portion(let portion):
            let portionRange = Self.resolveMonthPortion(
                portion: portion,
                baseDate: startDate,
                calendar: calendar
            )
            return ScheduleDateRange(start: portionRange.start, end: portionRange.end)
        }
    }

    static func lastCoveredDay(start: Date, pastEnd: Date, calendar: Calendar) -> Date {
        guard pastEnd > start else { return start }
        return calendar.date(byAdding: .day, value: -1, to: pastEnd) ?? start
    }

    static func shiftedDateRange(
        _ dateRange: ScheduleDateRange,
        by deltaDays: Int,
        calendar: Calendar
    ) -> ScheduleDateRange {
        let startDate = calendar.date(
            byAdding: .day,
            value: deltaDays,
            to: dateRange.start
        ) ?? dateRange.start
        let endDate = calendar.date(
            byAdding: .day,
            value: deltaDays,
            to: dateRange.end
        ) ?? dateRange.end
        return ScheduleDateRange(start: startDate, end: endDate)
    }

    static func resolvedWindow(
        from dateRange: ScheduleDateRange,
        windowDuration: WindowDuration?,
        calendar: Calendar
    ) -> ResolvedWindow {
        let precision = Self.derivePrecision(
            windowDuration: windowDuration,
            calendar: calendar
        )
        let dueAt = precision == .day ? dateRange.start : nil
        return ResolvedWindow(
            windowStart: dateRange.start.isoDateString(in: calendar.timeZone),
            windowEnd: dateRange.end.isoDateString(in: calendar.timeZone),
            precision: precision,
            dueAt: dueAt
        )
    }

    static func makeSchoolEntryDate(
        year: Int,
        month: Int = 3,
        day: Int = 1
    ) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return Self.gregorianCalendar.date(from: components) ?? Date()
    }

    static func fallbackWindow(date: Date, timeZone: TimeZone) -> ResolvedWindow {
        let dateStr = date.isoDateString(in: timeZone)
        return ResolvedWindow(
            windowStart: dateStr,
            windowEnd: dateStr,
            precision: .day,
            dueAt: date
        )
    }
    static func fallbackWindow(civilDate: String) -> ResolvedWindow {
        ResolvedWindow(
            windowStart: civilDate,
            windowEnd: civilDate,
            precision: .day,
            dueAt: CivilDatePolicy.parse(civilDate)
        )
    }
}
