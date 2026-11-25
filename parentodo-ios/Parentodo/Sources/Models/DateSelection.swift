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
        case .thisWeek: return "this-week"
        case .nextWeek: return "next-week"
        case .month(let year, let month):
            return "month-\(year)-\(month)"
        }
    }

    /// `calendar` is the New Todo sheet's Gregorian calendar; month chips are named in it.
    func displayName(in calendar: Calendar) -> String {
        switch self {
        case .today: return AppStrings.home("time.category.today", defaultValue: "Today")
        case .tomorrow: return AppStrings.home("time.category.tomorrow", defaultValue: "Tomorrow")
        case .thisWeek: return AppStrings.home("time.category.this_week", defaultValue: "This Week")
        case .nextWeek: return AppStrings.home("time.category.next_week", defaultValue: "Next Week")
        case .month(let year, let month):
            guard (1...12).contains(month),
                  let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else {
                return "\(month)"
            }
            let locale = calendar.locale ?? .current
            return date.formatted(
                Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                    .month(.abbreviated)
            )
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
        calendar: Calendar = .current,
        today: Date = Date()
    ) -> ResolvedWindow {
        switch chip {
        case .today:
            return Self.resolveExactDay(today, calendar: calendar)
        case .tomorrow:
            let tomorrow = calendar.date(
                byAdding: .day,
                value: 1,
                to: calendar.civilNoon(of: today)
            ) ?? today
            return Self.resolveExactDay(tomorrow, calendar: calendar)
        case .thisWeek:
            return Self.resolveWeek(offset: 0, calendar: calendar, today: today)
        case .nextWeek:
            return Self.resolveWeek(offset: 1, calendar: calendar, today: today)
        case .month(let year, let month):
            return Self.resolveMonth(
                year: year,
                month: month,
                portion: portion,
                selectedDate: selectedDate,
                calendar: calendar
            )
        }
    }
}

// MARK: - Past Window Rule (SR-074, Q-01)

extension DateSelection {
    /// A Custom Todo window may end today but not before it. Both values are civil "YYYY-MM-DD" strings.
    static func endsBeforeToday(windowEnd: String, today: String) -> Bool {
        windowEnd < today
    }

    /// A window as a Todo document stores it: "YYYY-MM-DD" strings and the precision's raw value.
    struct WindowKey: Equatable, Sendable {
        let start: String?
        let end: String?
        let precision: String?
    }

    /// SR-074: a new window (`stored` nil) or a changed one must not end before today. The stored
    /// window passes unchanged, so an overdue Todo still takes a title or memo edit. The form and
    /// the edit transaction both call this, so the two cannot disagree on what counts as a change.
    static func refusesWindow(_ window: WindowKey, stored: WindowKey?, today: String) -> Bool {
        guard let end = window.end, endsBeforeToday(windowEnd: end, today: today) else { return false }
        return window != stored
    }

    /// SR-032: a month portion is offered only while its window still ends today or later.
    /// Date stays offered while the month has a day left; the picker then starts at today.
    static func isSelectable(
        year: Int,
        month: Int,
        portion: MonthPortionSelection,
        calendar: Calendar,
        today: Date
    ) -> Bool {
        let window = resolveMonth(
            year: year,
            month: month,
            portion: portion == .specificDate ? .whole : portion,
            selectedDate: nil,
            calendar: calendar
        )
        return !endsBeforeToday(windowEnd: window.windowEnd, today: today.isoDateString(in: calendar.timeZone))
    }
}

// MARK: - Month Chip Generation

extension DateSelection {
    /// 동적 월 칩 범위 생성.
    static func monthChips(
        guideMaxWindowEnd: String? = nil,
        calendar: Calendar = .current
    ) -> [DateChipCategory] {
        let today = Date()
        let currentComps = calendar.dateComponents(
            [.year, .month],
            from: today
        )
        guard let currentYear = currentComps.year,
              let currentMonth = currentComps.month
        else {
            return []
        }

        let (endYear, endMonth) = Self.computeEndBounds(
            guideMaxWindowEnd: guideMaxWindowEnd,
            currentYear: currentYear,
            currentMonth: currentMonth,
            today: today,
            calendar: calendar
        )

        var chips: [DateChipCategory] = []
        var year = currentYear
        var month = currentMonth
        while year < endYear || (year == endYear && month <= endMonth) {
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
                [.year, .month],
                from: endDate
            )
            let guideEnd = (
                year: comps.year ?? currentYear + 1,
                month: comps.month ?? currentMonth
            )
            if (guideEnd.year, guideEnd.month) >= (currentYear, currentMonth) {
                return guideEnd
            }
        }

        guard let futureDate = calendar.date(
            byAdding: .month,
            value: 11,
            to: today
        ) else {
            return (currentYear + 1, currentMonth)
        }
        let comps = calendar.dateComponents(
            [.year, .month],
            from: futureDate
        )
        return (
            comps.year ?? currentYear + 1,
            comps.month ?? currentMonth
        )
    }
}
