import Foundation

/// Vectors where the Swift outcome differs from the Node one. Each listed vector must still differ, and in
/// the class listed: a vector that starts to agree, or differs in another way, fails the suite. Generated
/// from the suite's own PARITY-DIFF output; the full rows (input, Node, Swift) are in lane-sr.md, Round 2.
enum ShiftParityKnownDifferences {
    /// iOS's today (the device's civil date, ScheduleEditViewModel.today) is later than the server's today
    /// (earliestCivilToday, UTC-12). Both plan the same rows; a row ending between the two days is refused on
    /// iOS and accepted by the server.
    static let todayAhead = "today-ahead"

    /// A custom Todo moved by a month or a year. Both start on the same day; the server moves the end with the
    /// Guide month rule (a window ending on a month's last day ends on the new month's last day), iOS keeps
    /// the window's length in days (ScheduleShiftService.shiftCustomTodo).
    static let customMonthEnd = "custom-month-end"

    static let vectors: [String: String] = [
        "v0062": todayAhead,
        "v0086": customMonthEnd,
        "v0241": todayAhead,
        "v0279": customMonthEnd,
        "v0496": customMonthEnd,
        "v0499": customMonthEnd,
        "v0603": todayAhead,
        "v0683": customMonthEnd,
        "v0793": todayAhead,
        "v0988": todayAhead,
        "v0996": todayAhead,
        "v1020": customMonthEnd,
        "v1211": customMonthEnd,
        "v1274": todayAhead,
        "v1303": customMonthEnd,
        "v1333": todayAhead,
        "v1722": customMonthEnd
    ]

    static func classify(_ vector: ServerParityVector, node: ShiftParityOutcome, swift: ShiftParityOutcome) -> String {
        switch (node, swift) {
        case let (.moved(rows), .refused(_, planned)) where rows == planned && vector.localToday > vector.serverToday:
            return todayAhead
        case let (.moved(rows), .moved(swiftRows))
            where vector.kind == "custom" && sameStarts(rows, swiftRows) && rows != swiftRows:
            return customMonthEnd
        case (.moved, .moved): return "plan"
        case (.refused, .moved): return "swift-moves-node-refuses"
        case (.moved, .refused): return "swift-refuses-other-plan"
        case (_, .threw): return "swift-threw"
        default: return "refusal-code"
        }
    }

    private static func sameStarts(_ lhs: [ShiftParityRow], _ rhs: [ShiftParityRow]) -> Bool {
        lhs.map { "\($0.id) \($0.windowStart)" } == rhs.map { "\($0.id) \($0.windowStart)" }
    }
}
