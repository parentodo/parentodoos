import Foundation

extension Calendar {
    static func gregorian(matching device: Calendar) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = device.locale
        calendar.timeZone = device.timeZone
        calendar.firstWeekday = device.firstWeekday
        calendar.minimumDaysInFirstWeek = device.minimumDaysInFirstWeek
        return calendar
    }

    /// Wide name of Gregorian `month` (1...12) in this calendar's locale.
    func gregorianMonthName(_ month: Int) -> String {
        let gregorian = Self.gregorian(matching: self)
        guard (1...12).contains(month),
              let date = gregorian.date(from: DateComponents(year: 2_000, month: month, day: 1)) else {
            return "\(month)"
        }
        return date.formatted(
            Date.FormatStyle(locale: locale ?? .current, calendar: gregorian, timeZone: timeZone).month(.wide)
        )
    }
}
