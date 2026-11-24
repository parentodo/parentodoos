import Foundation

/// Vectors where the Swift outcome differs from the Node one. Each listed vector must still differ, and in
/// the class listed: a vector that starts to agree, or differs in another way, fails the suite. Generated
/// from the suite's own PARITY-DIFF output; the full rows (input, Node, Swift) are in lane-sr.md, Round 2.
enum ShiftParityKnownDifferences {
    /// iOS's today (the device's civil date, ScheduleEditViewModel.today) is later than the server's today
    /// (earliestCivilToday, UTC-12). Both plan the same rows; a row ending between the two days is refused on
    /// iOS and accepted by the server.
    static let todayAhead = "today-ahead"

    static let vectors: [String: String] = [
        "v0062": todayAhead,
        "v0241": todayAhead,
        "v0603": todayAhead,
        "v0793": todayAhead,
        "v0988": todayAhead,
        "v0996": todayAhead,
        "v1274": todayAhead,
        "v1333": todayAhead
    ]

    static func classify(_ vector: ServerParityVector, node: ShiftParityOutcome, swift: ShiftParityOutcome) -> String {
        switch (node, swift) {
        case let (.moved(rows), .refused(_, planned)) where rows == planned && vector.localToday > vector.serverToday:
            return todayAhead
        case (.moved, .moved): return "plan"
        case (.refused, .moved): return "swift-moves-node-refuses"
        case (.moved, .refused): return "swift-refuses-other-plan"
        case (_, .threw): return "swift-threw"
        default: return "refusal-code"
        }
    }
}
