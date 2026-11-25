import Foundation

/// The one place in Sources that adds years or months to a date, the way the server does
/// (functions/src/lifecycle-dates.js addCalendarComponents): year * 12 + month in one step from day 1, one clamp of
/// the day, then weeks and days. Foundation clamps after the year and again after the month, so Feb 29 + 1 year
/// 1 month lands a day early there (F-1), and on iOS 26.3.1 it moves Feb 29 by -24 months to Mar 1.
/// The architecture rule CIVIL_MONTH_MATH (ArchitectureRules, Rules/CivilMonthRules.swift) refuses Foundation month and
/// year arithmetic everywhere else in Sources, and in any other function of this file.
extension Calendar {
    func civilDate(byAdding components: DateComponents, to date: Date) -> Date? {
        let months = (components.year ?? 0) * 12 + (components.month ?? 0)
        let weeks = (components.weekOfYear ?? 0) + (components.weekOfMonth ?? 0)
        guard let moved = addingCivilMonths(months, to: date) else { return nil }
        return self.date(byAdding: .day, value: weeks * 7 + (components.day ?? 0), to: moved)
    }

    func addingCivilMonths(_ months: Int, to date: Date) -> Date? {
        guard months != 0 else { return date }
        let day = component(.day, from: date)
        guard let first = self.date(byAdding: .day, value: 1 - day, to: date),
              let movedFirst = self.date(byAdding: .month, value: months, to: first),
              let length = range(of: .day, in: .month, for: movedFirst)?.count else { return nil }
        return self.date(byAdding: .day, value: min(day, length) - 1, to: movedFirst)
    }
}
