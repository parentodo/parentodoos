import Foundation

/// SR-075 (Q-10 and its exception OD-2): where a Custom Todo's window ends when its start moves to `newStart`. It
/// keeps its length in days, except that a whole calendar month (the 1st to that month's last day) moved to a 1st
/// stays a whole month (Feb 1-28 to Mar 1-31). The server's planChainShiftCommit writes the same end.
extension ScheduleShiftService {
    static func customWindowEnd(start: String, end: String, newStart: String) throws -> String {
        if try isFirstOfMonth(start), try lastDayOfMonth(startingOn: start) == end, try isFirstOfMonth(newStart) {
            return try lastDayOfMonth(startingOn: newStart)
        }
        return try addDays(daysBetween(start, newStart), to: end)
    }

    private static func isFirstOfMonth(_ date: String) throws -> Bool {
        CivilDatePolicy.calendar.component(.day, from: try dateOnlyPayload(from: date, field: "windowStart")) == 1
    }

    private static func lastDayOfMonth(startingOn first: String) throws -> String {
        try addDays(-1, to: addOffset(DateComponents(month: 1), to: first))
    }
}
