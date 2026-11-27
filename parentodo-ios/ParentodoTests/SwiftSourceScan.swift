import Foundation

/// Swift source as the source-scan pins read it. RED-FIRST STAND-IN: the old per-line rule (a match is a line that
/// contains the needle before any "//"), kept only to show the new pins fail on it; replaced by the token scan.
struct SwiftSourceScan {
    struct Match {
        /// 1-based line of the match's first character.
        let line: Int
        /// The scanned text after the match, for a pin that reads what follows (a literal).
        let following: Substring
    }

    private let lines: [String]

    init(_ source: String, keepingStringLiterals: Bool = false) {
        lines = source.components(separatedBy: "\n").map { $0.components(separatedBy: "//").first ?? $0 }
    }

    func matches(of needle: String) -> [Match] {
        lines.enumerated().compactMap { index, line in
            line.range(of: needle).map { Match(line: index + 1, following: line[$0.upperBound...]) }
        }
    }

    func count(of needle: String) -> Int { matches(of: needle).count }

    /// Every .swift file under root, with its text.
    static func swiftFiles(under root: URL) throws -> [(url: URL, text: String)] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [(url: URL, text: String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            files.append((url, try String(contentsOf: url, encoding: .utf8)))
        }
        return files
    }
}
