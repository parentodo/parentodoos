import Foundation

// MARK: - Month Range Request

struct MonthRangeRequest {
    let year: Int
    let month: Int
    let startDay: Int
    let endDay: Int?
    let precision: Precision
    let calendar: Calendar

    init(
        year: Int,
        month: Int,
        portion: MonthPortionSelection,
        calendar: Calendar
    ) {
        self.year = year
        self.month = month
        self.calendar = calendar

        switch portion {
        case .early:
            startDay = 1
            endDay = 10
            precision = .monthPortion
        case .mid:
            startDay = 11
            endDay = 20
            precision = .monthPortion
        case .late:
            startDay = 21
            endDay = nil
            precision = .monthPortion
        case .whole, .specificDate:
            startDay = 1
            endDay = nil
            precision = .month
        }
    }
}

extension DateSelection {
    static func resolveExactDay(
        _ date: Date,
        calendar: Calendar
    ) -> ResolvedWindow {
        let dateStr = date.isoDateString(in: calendar.timeZone)
        let startOfDay = calendar.startOfDay(for: date)
        return ResolvedWindow(
            windowStart: dateStr,
            windowEnd: dateStr,
            precision: .day,
            dueAt: startOfDay
        )
    }

    static func resolveWeek(
        offset: Int,
        calendar: Calendar,
        today: Date = Date()
    ) -> ResolvedWindow {
        let weekComps = calendar.dateComponents(
            [.yearForWeekOfYear, .weekOfYear],
            from: today
        )
        guard let weekStart = calendar.date(from: weekComps),
              let baseStart = calendar.date(
                  byAdding: .weekOfYear,
                  value: offset,
                  to: weekStart
              ),
              let baseEnd = calendar.date(
                  byAdding: .day,
                  value: 6,
                  to: baseStart
              )
        else {
            return Self.resolveExactDay(today, calendar: calendar)
        }
        return ResolvedWindow(
            windowStart: baseStart.isoDateString(in: calendar.timeZone),
            windowEnd: baseEnd.isoDateString(in: calendar.timeZone),
            precision: .week,
            dueAt: nil
        )
    }

    static func resolveMonth(
        year: Int,
        month: Int,
        portion: MonthPortionSelection?,
        selectedDate: Date?,
        calendar: Calendar
    ) -> ResolvedWindow {
        let selectedPortion = portion ?? .whole
        if case .specificDate = selectedPortion, let selectedDate {
            return Self.resolveExactDay(selectedDate, calendar: calendar)
        }

        let rangeRequest = MonthRangeRequest(
            year: year,
            month: month,
            portion: selectedPortion,
            calendar: calendar
        )
        return Self.resolveMonthRange(for: rangeRequest)
    }

    static func resolveMonthRange(
        for request: MonthRangeRequest
    ) -> ResolvedWindow {
        var components = DateComponents()
        components.year = request.year
        components.month = request.month
        components.day = request.startDay

        guard let startDate = request.calendar.date(from: components) else {
            let fallback = Date().isoDateString(in: request.calendar.timeZone)
            return ResolvedWindow(
                windowStart: fallback,
                windowEnd: fallback,
                precision: .day,
                dueAt: nil
            )
        }

        let endDate = Self.computeEndDate(
            from: startDate,
            request: request
        )
        return ResolvedWindow(
            windowStart: startDate.isoDateString(in: request.calendar.timeZone),
            windowEnd: endDate.isoDateString(in: request.calendar.timeZone),
            precision: request.precision,
            dueAt: nil
        )
    }

    static func computeEndDate(
        from startDate: Date,
        request: MonthRangeRequest
    ) -> Date {
        if let endDay = request.endDay {
            var endComponents = DateComponents()
            endComponents.year = request.year
            endComponents.month = request.month
            endComponents.day = endDay
            return request.calendar.date(from: endComponents) ?? startDate
        }

        let monthComponents = request.calendar.dateComponents(
            [.year, .month],
            from: startDate
        )
        guard let monthStart = request.calendar.date(from: monthComponents),
              let nextMonth = request.calendar.date(
                  byAdding: .month,
                  value: 1,
                  to: monthStart
              ),
              let lastDay = request.calendar.date(
                  byAdding: .day,
                  value: -1,
                  to: nextMonth
              )
        else {
            return startDate
        }
        return lastDay
    }
}
