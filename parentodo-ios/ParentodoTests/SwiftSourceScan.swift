import Foundation

/// Swift source as the source-scan pins read it: comments removed, string-literal contents removed (kept, with
/// keepingStringLiterals, for a pin that reads a literal), and whitespace outside literals dropped. A needle is matched
/// with its own whitespace dropped too, so a call split over lines counts once, two calls on one line count twice, and a
/// call in a comment or inside a string literal does not count. Counting by line misses the first and miscounts the
/// second (review train4-r3 of SignOutCallSiteTests).
struct SwiftSourceScan {
    struct Match {
        /// 1-based line of the match's first character.
        let line: Int
        /// The scanned text after the match, for a pin that reads what follows (a literal).
        let following: Substring
    }

    private let code: String
    private let lineOfOffset: [Int]

    init(_ source: String, keepingStringLiterals keep: Bool = false) {
        var scanner = Scanner(source: Array(source), keep: keep)
        scanner.run()
        code = String(scanner.out)
        lineOfOffset = scanner.lines
    }

    func matches(of needle: String) -> [Match] {
        let wanted = Array(needle.filter { !$0.isWhitespace })
        let chars = Array(code)
        guard !wanted.isEmpty, chars.count >= wanted.count else { return [] }
        var found: [Match] = []
        var offset = 0
        while offset <= chars.count - wanted.count {
            if chars[offset] == wanted[0], Array(chars[offset..<offset + wanted.count]) == wanted {
                let rest = code.index(code.startIndex, offsetBy: offset + wanted.count)
                found.append(Match(line: lineOfOffset[offset], following: code[rest...]))
                offset += wanted.count
            } else {
                offset += 1
            }
        }
        return found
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

    /// One pass over the characters: code, a line comment, a nested block comment, or a string literal (plain,
    /// multi-line, raw with any number of #).
    private struct Scanner {
        let source: [Character]
        let keep: Bool
        var out: [Character] = []
        var lines: [Int] = []
        var index = 0
        var line = 1

        init(source: [Character], keep: Bool) {
            self.source = source
            self.keep = keep
        }

        private func peek(_ ahead: Int = 0) -> Character? {
            index + ahead < source.count ? source[index + ahead] : nil
        }

        private mutating func advance() {
            if source[index] == "\n" { line += 1 }
            index += 1
        }

        private mutating func emit(_ character: Character) {
            out.append(character)
            lines.append(line)
        }

        mutating func run() {
            while index < source.count {
                let character = source[index]
                if character == "/", peek(1) == "/" {
                    while index < source.count, source[index] != "\n" { advance() }
                } else if character == "/", peek(1) == "*" {
                    skipBlockComment()
                } else if let hashes = literalStart() {
                    readLiteral(hashes: hashes)
                } else {
                    if !character.isWhitespace { emit(character) }
                    advance()
                }
            }
        }

        private mutating func skipBlockComment() {
            var depth = 0
            repeat {
                if peek() == "/", peek(1) == "*" {
                    depth += 1
                    advance(); advance()
                } else if peek() == "*", peek(1) == "/" {
                    depth -= 1
                    advance(); advance()
                } else {
                    advance()
                }
            } while depth > 0 && index < source.count
        }

        /// The number of # before a quote that opens a literal here, or nil when no literal starts here (#if stays).
        private func literalStart() -> Int? {
            var hashes = 0
            while peek(hashes) == "#" { hashes += 1 }
            return peek(hashes) == "\"" ? hashes : nil
        }

        private mutating func readLiteral(hashes: Int) {
            for _ in 0..<hashes { advance() }
            let multiline = peek() == "\"" && peek(1) == "\"" && peek(2) == "\""
            let quotes = multiline ? 3 : 1
            for _ in 0..<quotes { advance() }
            emit("\"")
            while index < source.count {
                if closes(quotes: quotes, hashes: hashes) {
                    for _ in 0..<(quotes + hashes) { advance() }
                    break
                }
                if hashes == 0, source[index] == "\\", index + 1 < source.count {
                    if keep { emit(source[index]); emit(source[index + 1]) }
                    advance(); advance()
                    continue
                }
                if keep { emit(source[index]) }
                advance()
            }
            emit("\"")
        }

        private func closes(quotes: Int, hashes: Int) -> Bool {
            for offset in 0..<quotes where peek(offset) != "\"" { return false }
            for offset in 0..<hashes where peek(quotes + offset) != "#" { return false }
            return true
        }
    }
}
