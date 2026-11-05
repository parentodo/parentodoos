import Foundation

/// Stored Todo dates are Gregorian civil dates, interpreted in the scheduling time zone.
enum NotificationCivilDate {
    static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = CivilDatePolicy.calendar
        calendar.timeZone = timeZone
        return calendar
    }

    static func parse(_ value: String, timeZone: TimeZone = .current) -> Date? {
        guard let civilDate = CivilDatePolicy.parse(value) else { return nil }
        let components = CivilDatePolicy.calendar.dateComponents([.year, .month, .day], from: civilDate)
        let calendar = Self.calendar(in: timeZone)
        guard let date = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day], from: date) == components else { return nil }
        return date
    }

    static func key(for date: Date, timeZone: TimeZone) -> String {
        let components = calendar(in: timeZone).dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}
