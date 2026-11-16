import Foundation

extension Calendar {
    /// Todo windows and selections are Gregorian on the wire, whatever calendar the device uses.
    static func gregorian(matching device: Calendar) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = device.locale
        calendar.timeZone = device.timeZone
        calendar.firstWeekday = device.firstWeekday
        calendar.minimumDaysInFirstWeek = device.minimumDaysInFirstWeek
        return calendar
    }
}
