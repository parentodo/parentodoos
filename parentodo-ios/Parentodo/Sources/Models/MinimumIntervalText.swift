import Foundation

/// A minimum interval as the parent reads it ("2 weeks", "2주", "2週間"). Guide intervals use
/// the scheduling fields only (year, month, weekOfYear, day); weekOfYear is a count of weeks.
enum MinimumIntervalText {
    static func format(_ interval: DateComponents, calendar: Calendar) -> String {
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.year, .month, .weekOfMonth, .day]
        var duration = DateComponents()
        duration.year = interval.year
        duration.month = interval.month
        duration.weekOfMonth = interval.weekOfYear
        duration.day = interval.day
        return formatter.string(from: duration) ?? ""
    }
}
