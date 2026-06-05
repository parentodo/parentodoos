import Foundation

// MARK: - Date Chip Category

/// 1단 칩 카테고리: 고정 칩(Today/Tomorrow/Week) + 동적 월 칩.
enum DateChipCategory: Hashable, Identifiable {
    case today
    case tomorrow
    case thisWeek
    case nextWeek
    case month(year: Int, month: Int)

    var id: String {
        switch self {
        case .today: return "today"
        case .tomorrow: return "tomorrow"
        case .thisWeek: return "thisWeek"
        case .nextWeek: return "nextWeek"
        case .month(let year, let month):
            return "month-\(year)-\(month)"
        }
    }

    var displayName: String {
        switch self {
        case .today: return AppStrings.localized("time.category.today", defaultValue: "Today")
        case .tomorrow: return AppStrings.localized("time.category.tomorrow", defaultValue: "Tomorrow")
        case .thisWeek: return AppStrings.localized("time.category.this_week", defaultValue: "This Week")
        case .nextWeek: return AppStrings.localized("time.category.next_week", defaultValue: "Next Week")
        case .month(let year, let month):
            guard (1...12).contains(month),
                  let date = Calendar(identifier: .gregorian).date(
                      from: DateComponents(year: year, month: month, day: 1)
                  ) else {
                return "\(month)"
            }
            return date.formatted(.dateTime.month(.abbreviated))
        }
    }

    var hasEmoji: Bool {
        switch self {
        case .today, .tomorrow, .thisWeek: return true
        default: return false
        }
    }
}

// MARK: - Month Portion Selection

/// 2단 칩: 월 칩 선택 후 세부 기간 선택.
enum MonthPortionSelection: String, CaseIterable, Identifiable {
    case whole = "All"
    case early = "Early"
    case mid = "Mid"
    case late = "Late"
    case specificDate = "Date"

    var id: String { rawValue }
}

// MARK: - Date Selection Resolution

/// Fuzzy date 선택 → window 매핑 (순수 함수).
/// ResolvedWindow는 ScheduleRule.swift의 기존 타입을 재사용.
enum DateSelection {

    /// 선택된 칩 + portion 조합을 Todo 필드 값으로 변환.
    static func resolve(
        chip: DateChipCategory,
        portion: MonthPortionSelection? = nil,
        selectedDate: Date? = nil,
        calendar: Calendar = .current
    ) -> ResolvedWindow {
        switch chip {
        case .today:
            return resolveExactDay(Date(), calendar: calendar)

        case .tomorrow:
            let date = calendar.date(
                byAdding: .day, value: 1, to: Date()
            ) ?? Date()
            return resolveExactDay(date, calendar: calendar)

        case .thisWeek:
            return resolveWeek(offset: 0, calendar: calendar)

        case .nextWeek:
            return resolveWeek(offset: 1, calendar: calendar)

        case .month(let year, let month):
            return resolveMonth(
                year: year, month: month,
                portion: portion,
                selectedDate: selectedDate,
                calendar: calendar
            )
        }
    }

    // MARK: - Exact Day

    private static func resolveExactDay(
        _ date: Date,
        calendar: Calendar
    ) -> ResolvedWindow {
        let dateStr = date.isoDateString
        let startOfDay = calendar.startOfDay(for: date)
        return ResolvedWindow(
            windowStart: dateStr,
            windowEnd: dateStr,
            precision: .day,
            dueAt: startOfDay
        )
    }

    // MARK: - Week Resolution

    private static func resolveWeek(
        offset: Int,
        calendar: Calendar
    ) -> ResolvedWindow {
        let today = Date()
        let weekComps = calendar.dateComponents(
            [.yearForWeekOfYear, .weekOfYear], from: today
        )
        guard let weekStart = calendar.date(from: weekComps),
              let baseStart = calendar.date(
                  byAdding: .weekOfYear, value: offset, to: weekStart
              ),
              let baseEnd = calendar.date(
                  byAdding: .day, value: 6, to: baseStart
              )
        else {
            return resolveExactDay(today, calendar: calendar)
        }
        return ResolvedWindow(
            windowStart: baseStart.isoDateString,
            windowEnd: baseEnd.isoDateString,
            precision: .week,
            dueAt: nil
        )
    }

    // MARK: - Month Resolution

    private static func resolveMonth(
        year: Int,
        month: Int,
        portion: MonthPortionSelection?,
        selectedDate: Date?,
        calendar: Calendar
    ) -> ResolvedWindow {
        let p = portion ?? .whole

        switch p {
        case .specificDate:
            if let date = selectedDate {
                return resolveExactDay(date, calendar: calendar)
            }
            return monthRange(
                year: year, month: month,
                startDay: 1, endDay: nil,
                precision: .month, calendar: calendar
            )

        case .whole:
            return monthRange(
                year: year, month: month,
                startDay: 1, endDay: nil,
                precision: .month, calendar: calendar
            )

        case .early:
            return monthRange(
                year: year, month: month,
                startDay: 1, endDay: 10,
                precision: .monthPortion, calendar: calendar
            )

        case .mid:
            return monthRange(
                year: year, month: month,
                startDay: 11, endDay: 20,
                precision: .monthPortion, calendar: calendar
            )

        case .late:
            return monthRange(
                year: year, month: month,
                startDay: 21, endDay: nil,
                precision: .monthPortion, calendar: calendar
            )
        }
    }

    // MARK: - Month Range Helper

    private struct MonthRangeParams {
        let year: Int
        let month: Int
        let startDay: Int
        let endDay: Int?
        let precision: Precision
    }

    private static func monthRange(
        year: Int,
        month: Int,
        startDay: Int,
        endDay: Int?,
        precision: Precision,
        calendar: Calendar
    ) -> ResolvedWindow {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = startDay

        guard let startDate = calendar.date(from: comps) else {
            let fallback = Date().isoDateString
            return ResolvedWindow(
                windowStart: fallback, windowEnd: fallback,
                precision: .day, dueAt: nil
            )
        }

        let endDate = computeEndDate(
            startDate: startDate,
            year: year, month: month,
            endDay: endDay, calendar: calendar
        )

        return ResolvedWindow(
            windowStart: startDate.isoDateString,
            windowEnd: endDate.isoDateString,
            precision: precision,
            dueAt: nil
        )
    }

    private static func computeEndDate(
        startDate: Date,
        year: Int,
        month: Int,
        endDay: Int?,
        calendar: Calendar
    ) -> Date {
        if let endDay {
            var endComps = DateComponents()
            endComps.year = year
            endComps.month = month
            endComps.day = endDay
            return calendar.date(from: endComps) ?? startDate
        }
        // Last day of the month
        let monthComps = calendar.dateComponents(
            [.year, .month], from: startDate
        )
        guard let monthStart = calendar.date(from: monthComps),
              let nextMonth = calendar.date(
                  byAdding: .month, value: 1, to: monthStart
              ),
              let lastDay = calendar.date(
                  byAdding: .day, value: -1, to: nextMonth
              )
        else {
            return startDate
        }
        return lastDay
    }

    // MARK: - Month Chip Generation

    /// 동적 월 칩 범위 생성.
    static func monthChips(
        guideMaxWindowEnd: String? = nil,
        calendar: Calendar = .current
    ) -> [DateChipCategory] {
        let today = Date()
        let currentComps = calendar.dateComponents(
            [.year, .month], from: today
        )
        guard let currentYear = currentComps.year,
              let currentMonth = currentComps.month
        else { return [] }

        let (endYear, endMonth) = computeEndBounds(
            guideMaxWindowEnd: guideMaxWindowEnd,
            currentYear: currentYear,
            currentMonth: currentMonth,
            today: today,
            calendar: calendar
        )

        var chips: [DateChipCategory] = []
        var year = currentYear
        var month = currentMonth

        while year < endYear
                || (year == endYear && month <= endMonth) {
            chips.append(.month(year: year, month: month))
            month += 1
            if month > 12 {
                month = 1
                year += 1
            }
        }

        return chips
    }

    private static func computeEndBounds(
        guideMaxWindowEnd: String?,
        currentYear: Int,
        currentMonth: Int,
        today: Date,
        calendar: Calendar
    ) -> (year: Int, month: Int) {
        if let maxEnd = guideMaxWindowEnd,
           let endDate = Date.fromISODateString(maxEnd) {
            let comps = calendar.dateComponents(
                [.year, .month], from: endDate
            )
            return (
                comps.year ?? currentYear + 1,
                comps.month ?? currentMonth
            )
        }
        guard let futureDate = calendar.date(
            byAdding: .month, value: 11, to: today
        ) else {
            return (currentYear + 1, currentMonth)
        }
        let comps = calendar.dateComponents(
            [.year, .month], from: futureDate
        )
        return (
            comps.year ?? currentYear + 1,
            comps.month ?? currentMonth
        )
    }
}
