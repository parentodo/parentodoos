import Foundation

// MARK: - WindowPattern

/// Deterministic date display pattern derived from schedule window data.
/// Locale-independent intermediate representation — Stage 1 output.
enum WindowPattern: Equatable, Sendable {
    case yearOnly(year: Int)
    case exactDate(year: Int, month: Int, day: Int)
    case singleMonth(year: Int, month: Int)
    case monthPortion(year: Int, month: Int, portion: MonthPortion)
    case monthRange(year: Int, startMonth: Int, endMonth: Int)
    case weekOfMonth(year: Int, month: Int, week: Int)
    case periodDays(year: Int, month: Int, day: Int, days: Int)
    case periodWeeks(year: Int, month: Int, day: Int, weeks: Int)
}

// MARK: - ISODate

/// Parsed year/month/day from an ISO date string. Avoids 3-member tuples.
private struct ISODate {
    let year: Int
    let month: Int
    let day: Int

    init?(_ iso: String) {
        let parts = iso.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else { return nil }
        year = y; month = m; day = d
    }
}

// MARK: - FormatContext

/// Bundles common formatting parameters to reduce function argument count.
private struct FormatContext {
    let prefix: String
    let lang: String
    let locale: Locale

    init(year: Int, currentYear: Int, locale: Locale) {
        self.prefix = year == currentYear ? "" : "\(year). "
        self.lang = locale.language.languageCode?.identifier ?? "en"
        self.locale = locale
    }
}

// MARK: - WindowDisplayFormatter

/// Formats resolved schedule windows into human-friendly, locale-aware strings.
///
/// Two-stage deterministic pipeline:
/// 1. `derivePattern()` — locale-independent pattern extraction
/// 2. `format()` — locale-dependent string rendering (KR / EN / JP)
struct WindowDisplayFormatter {

    // MARK: - Public Convenience

    /// Format from ResolvedWindow (used by ContentsView).
    static func format(
        _ window: ResolvedWindow,
        currentYear: Int = currentYearCached,
        locale: Locale = .current
    ) -> String {
        format(
            windowStart: window.windowStart,
            windowEnd: window.windowEnd,
            precision: window.precision,
            currentYear: currentYear,
            locale: locale
        )
    }

    /// Format from individual fields (used by Todo in HomeView).
    static func format(
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        currentYear: Int = currentYearCached,
        locale: Locale = .current
    ) -> String {
        guard let pattern = derivePattern(
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision
        ) else { return windowStart }
        return format(pattern, currentYear: currentYear, locale: locale)
    }

    // MARK: - Stage 1: Derive Pattern

    static func derivePattern(
        windowStart: String,
        windowEnd: String,
        precision: Precision
    ) -> WindowPattern? {
        guard let start = ISODate(windowStart) else { return nil }

        switch precision {
        case .year:
            return .yearOnly(year: start.year)
        case .day:
            return .exactDate(year: start.year, month: start.month, day: start.day)
        case .month:
            return deriveMonthPattern(start: start, windowEnd: windowEnd)
        case .monthPortion:
            return deriveMonthPortionPattern(start: start)
        case .week:
            let week = (start.day - 1) / 7 + 1
            return .weekOfMonth(year: start.year, month: start.month, week: week)
        case .period:
            return derivePeriodPattern(
                start: start, windowStart: windowStart, windowEnd: windowEnd
            )
        }
    }

    // MARK: - Stage 2: Format Pattern

    static func format(
        _ pattern: WindowPattern,
        currentYear: Int = currentYearCached,
        locale: Locale = .current
    ) -> String {
        switch pattern {
        case .yearOnly(let year):
            let lang = locale.language.languageCode?.identifier ?? "en"
            return lang == "ko" ? "\(year)년" : "\(year)"

        case .exactDate(let year, let month, let day):
            return formatExactDate(
                year: year, month: month, day: day,
                currentYear: currentYear, locale: locale
            )

        case .singleMonth(let year, let month):
            let ctx = FormatContext(year: year, currentYear: currentYear, locale: locale)
            return formatMonth(month, ctx: ctx)

        case .monthPortion(let year, let month, let portion):
            let ctx = FormatContext(year: year, currentYear: currentYear, locale: locale)
            return formatMonthPortion(month: month, portion: portion, ctx: ctx)

        case .monthRange(let year, let startMonth, let endMonth):
            let ctx = FormatContext(year: year, currentYear: currentYear, locale: locale)
            return formatMonthRange(start: startMonth, end: endMonth, ctx: ctx)

        case .weekOfMonth(let year, let month, let week):
            let ctx = FormatContext(year: year, currentYear: currentYear, locale: locale)
            return formatWeek(month: month, week: week, ctx: ctx)

        case .periodDays(let year, let month, let day, let days):
            let ctx = FormatContext(year: year, currentYear: currentYear, locale: locale)
            return formatPeriod(month: month, day: day, n: days, unit: .day, ctx: ctx)

        case .periodWeeks(let year, let month, let day, let weeks):
            let ctx = FormatContext(year: year, currentYear: currentYear, locale: locale)
            return formatPeriod(month: month, day: day, n: weeks, unit: .week, ctx: ctx)
        }
    }

    // MARK: - Internal

    static var currentYearCached: Int { gregorian.component(.year, from: Date()) }
}

// MARK: - Private: Pattern Derivation

private extension WindowDisplayFormatter {

    static var gregorian: Calendar { Calendar(identifier: .gregorian) }

    static func deriveMonthPortionPattern(start: ISODate) -> WindowPattern {
        let portion: MonthPortion
        switch start.day {
        case 1...10:  portion = .early
        case 11...20: portion = .mid
        default:      portion = .late
        }
        return .monthPortion(year: start.year, month: start.month, portion: portion)
    }

    static func deriveMonthPattern(start: ISODate, windowEnd: String) -> WindowPattern {
        if let end = ISODate(windowEnd), end.month != start.month {
            // end == 1st of next month means "whole single month", not a range
            let nextMonth = start.month == 12 ? 1 : start.month + 1
            if end.day == 1, end.month == nextMonth {
                return .singleMonth(year: start.year, month: start.month)
            }
            return .monthRange(year: start.year, startMonth: start.month, endMonth: end.month)
        }
        return .singleMonth(year: start.year, month: start.month)
    }

    static func derivePeriodPattern(
        start: ISODate, windowStart: String, windowEnd: String
    ) -> WindowPattern {
        guard let s = Date.fromISODateString(windowStart),
              let e = Date.fromISODateString(windowEnd) else {
            return .exactDate(year: start.year, month: start.month, day: start.day)
        }
        let days = gregorian.dateComponents([.day], from: s, to: e).day ?? 0
        guard days > 0 else {
            return .exactDate(year: start.year, month: start.month, day: start.day)
        }
        if days % 7 == 0 {
            return .periodWeeks(year: start.year, month: start.month, day: start.day, weeks: days / 7)
        }
        return .periodDays(year: start.year, month: start.month, day: start.day, days: days)
    }
}

// MARK: - Private: Locale Formatting

private extension WindowDisplayFormatter {

    enum DurationUnit { case day, week }

    static func formatMonth(_ month: Int, ctx: FormatContext) -> String {
        switch ctx.lang {
        case "ko": return "\(ctx.prefix)\(month)월 중"
        case "ja": return "\(ctx.prefix)\(month)月頃"
        default:   return "\(ctx.prefix)\(monthFull(month, locale: ctx.locale))"
        }
    }

    static func formatMonthPortion(month: Int, portion: MonthPortion, ctx: FormatContext) -> String {
        switch ctx.lang {
        case "ko":
            let suffix: String
            switch portion {
            case .early: suffix = "초"
            case .mid:   suffix = "중"
            case .late:  suffix = "말"
            }
            return "\(ctx.prefix)\(month)월 \(suffix)"
        case "ja":
            let suffix: String
            switch portion {
            case .early: suffix = "上旬"
            case .mid:   suffix = "中旬"
            case .late:  suffix = "下旬"
            }
            return "\(ctx.prefix)\(month)月\(suffix)"
        default:
            let label: String
            switch portion {
            case .early: label = "early"
            case .mid:   label = "mid"
            case .late:  label = "late"
            }
            let m = monthShort(month, locale: ctx.locale)
            return "\(ctx.prefix)\(label) \(m)"
        }
    }

    static func formatMonthRange(start: Int, end: Int, ctx: FormatContext) -> String {
        switch ctx.lang {
        case "ko": return "\(ctx.prefix)\(start)월~\(end)월 중"
        case "ja": return "\(ctx.prefix)\(start)月〜\(end)月頃"
        default:
            let s = monthShort(start, locale: ctx.locale)
            let e = monthShort(end, locale: ctx.locale)
            return "\(ctx.prefix)\(s)–\(e)"
        }
    }

    static func formatWeek(month: Int, week: Int, ctx: FormatContext) -> String {
        switch ctx.lang {
        case "ko": return "\(ctx.prefix)\(month)월 \(week)째주"
        case "ja": return "\(ctx.prefix)\(month)月第\(week)週"
        default:
            let m = monthShort(month, locale: ctx.locale)
            return "\(ctx.prefix)\(ordinal(week)) week of \(m)"
        }
    }

    static func formatPeriod(
        month: Int, day: Int, n: Int, unit: DurationUnit, ctx: FormatContext
    ) -> String {
        switch ctx.lang {
        case "ko":
            let suffix = unit == .day ? "일간" : "주간"
            return "\(ctx.prefix)\(month)/\(day)부터 \(n)\(suffix)"
        case "ja":
            let suffix = unit == .day ? "日間" : "週間"
            return "\(ctx.prefix)\(month)/\(day)〜\(n)\(suffix)"
        default:
            let m = monthShort(month, locale: ctx.locale)
            let label: String
            switch unit {
            case .day:  label = n == 1 ? "day" : "days"
            case .week: label = n == 1 ? "week" : "weeks"
            }
            return "\(ctx.prefix)\(m) \(day), ~\(n) \(label)"
        }
    }

    static func formatExactDate(
        year: Int, month: Int, day: Int,
        currentYear: Int, locale: Locale
    ) -> String {
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day
        guard let date = gregorian.date(from: comps) else {
            return "\(year)-\(month)-\(day)"
        }

        let p = year == currentYear ? "" : "\(year). "
        let lang = locale.language.languageCode?.identifier ?? "en"

        switch lang {
        case "ko", "ja":
            let wd = narrowWeekday(date, locale: locale)
            return "\(p)\(month)/\(day) (\(wd))"
        default:
            let fmt = DateFormatter()
            fmt.locale = locale.withGregorianCalendar
            fmt.calendar = gregorian
            let tmpl = year == currentYear ? "MdEEE" : "yMdEEE"
            fmt.setLocalizedDateFormatFromTemplate(tmpl)
            return fmt.string(from: date)
        }
    }

    static func narrowWeekday(_ date: Date, locale: Locale) -> String {
        let fmt = DateFormatter()
        fmt.locale = locale
        fmt.dateFormat = "EEEEE"
        return fmt.string(from: date)
    }

    static func monthFull(_ month: Int, locale: Locale) -> String {
        var cal = gregorian
        cal.locale = locale
        guard month >= 1, month <= 12 else { return "\(month)" }
        return cal.monthSymbols[month - 1]
    }

    static func monthShort(_ month: Int, locale: Locale) -> String {
        var cal = gregorian
        cal.locale = locale
        guard month >= 1, month <= 12 else { return "\(month)" }
        return cal.shortMonthSymbols[month - 1]
    }

    static func ordinal(_ n: Int) -> String {
        switch n {
        case 1: "1st"
        case 2: "2nd"
        case 3: "3rd"
        default: "\(n)th"
        }
    }
}
