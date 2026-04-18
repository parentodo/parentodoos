/// A single architecture rule violation with Xcode-compatible output formatting.
struct Violation {
    let file: String
    let line: Int
    let column: Int
    let ruleID: String
    let message: String
    let fix: String

    /// Xcode-compatible error line: clicking it jumps to the exact source location.
    var xcodeError: String {
        "\(file):\(line):\(column): error: [ARCH:\(ruleID)] \(message)"
    }

    /// Companion note that tells the developer (or AI) exactly how to fix the problem.
    var xcodeNote: String {
        "\(file):\(line):\(column): note: [ARCH:\(ruleID)] Fix → \(fix)"
    }
}
