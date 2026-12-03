import Foundation

extension Todo {
    var windowStartDate: Date? { Date.fromISODateString(windowStart) }
    var windowEndDate: Date? { Date.fromISODateString(windowEnd) }

    var windowDisplayText: String {
        WindowDisplayFormatter.format(windowStart: windowStart, windowEnd: windowEnd, precision: precision)
    }

    var timeCategory: TimeCategory {
        TimeCategory.from(windowStart: windowStart, windowEnd: windowEnd)
    }

    var selectionWindowKey: DateSelection.WindowKey {
        DateSelection.WindowKey(start: windowStart, end: windowEnd, precision: precision.rawValue)
    }
}

extension ResolvedWindow {
    var startDate: Date? { Date.fromISODateString(windowStart) }
    var endDate: Date? { Date.fromISODateString(windowEnd) }
}
