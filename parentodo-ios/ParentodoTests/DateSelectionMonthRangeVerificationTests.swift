import Foundation
import Testing
@testable import Parentodo

@Suite("DateSelection Gregorian month ranges, 2024 through 2031")
struct DateSelectionMonthRangeVerificationTests {
    @Test(arguments: Array(2024...2031), Array(1...12))
    func monthPortions(year: Int, month: Int) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ScheduleResolver.gregorianCalendar.timeZone
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        let lastDay = lengths[month - 1]
        let cases: [(MonthPortionSelection, Int, Int, Precision)] = [
            (.whole, 1, lastDay, .month),
            (.early, 1, 10, .monthPortion),
            (.mid, 11, 20, .monthPortion),
            (.late, 21, lastDay, .monthPortion)
        ]
        for (portion, first, last, precision) in cases {
            let result = DateSelection.resolve(
                chip: .month(year: year, month: month), portion: portion, calendar: calendar
            )
            #expect(result.windowStart == String(format: "%04d-%02d-%02d", year, month, first))
            #expect(result.windowEnd == String(format: "%04d-%02d-%02d", year, month, last))
            #expect(result.precision == precision)
            #expect(result.dueAt == nil)
        }
    }
}
