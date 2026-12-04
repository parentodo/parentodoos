import Foundation

/// Vectors where the Swift outcome differs from the Node one. Each listed vector must still differ, and in
/// the class listed: a vector that starts to agree, or differs in another way, fails the suite. Generated
/// from the suite's own PARITY-DIFF output; the full rows (input, Node, Swift) are in lane-sr.md, Round 2.
/// The today-ahead class left with SR-006: a shift now carries the device time zone, and the server judges the
/// past window on the civil date in that zone, the day iOS judges on.
enum ShiftParityKnownDifferences {
    static let vectors: [String: String] = [:]

    static func classify(_ vector: ServerParityVector, node: ShiftParityOutcome, swift: ShiftParityOutcome) -> String {
        switch (node, swift) {
        case (.moved, .moved): return "plan"
        case (.refused, .moved): return "swift-moves-node-refuses"
        case (.moved, .refused): return "swift-refuses-other-plan"
        case (_, .threw): return "swift-threw"
        default: return "refusal-code"
        }
    }
}
