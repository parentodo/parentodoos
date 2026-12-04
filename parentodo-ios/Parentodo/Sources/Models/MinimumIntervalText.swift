import Foundation

/// A minimum interval as the parent reads it ("2 weeks", "2주", "2週間"). Guide intervals use
/// the scheduling fields only (year, month, weekOfYear, day); weekOfYear is a count of weeks.
enum MinimumIntervalText {
    static func format(_ interval: DateComponents, calendar: Calendar) -> String {
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        // Only the units the Guide set, so 10 days stays "10 days" and not "1 week, 3 days".
        var units: NSCalendar.Unit = []
        if interval.year != nil { units.insert(.year) }
        if interval.month != nil { units.insert(.month) }
        if interval.weekOfYear != nil { units.insert(.weekOfMonth) }
        if interval.day != nil { units.insert(.day) }
        formatter.allowedUnits = units
        var duration = DateComponents()
        duration.year = interval.year
        duration.month = interval.month
        duration.weekOfMonth = interval.weekOfYear
        duration.day = interval.day
        return formatter.string(from: duration) ?? ""
    }
}
