import Foundation

/// Swift source as the source-scan pins read it: comments removed, string and regex literal contents removed (string
/// text kept, with keepingStringLiterals, for a pin that reads a literal), and whitespace and backticks outside literals
/// dropped. The code inside a string interpolation, \( ... ), is scanned as code. A needle is matched with its own
/// whitespace dropped too, so a call split over lines counts once, two calls on one line count twice, and a call in a
/// comment or inside a string literal does not count. Counting by line misses the first and miscounts the second
/// (review train4-r3 of SignOutCallSiteTests). The scan reads unicode scalars and ends a line at \n, so a CRLF file
/// scans like an LF one and a combining mark after a quote leaves the quote a quote.
///
/// Known limits, which need a parser (the per-line rule missed them too):
/// - a method reference is not a match: let f = session.signOut, then try await f(.x);
/// - a call through a metatype value is not a match: let F = Firestore.self, then F.firestore();
/// - an enum case pattern that spells a needle is a match: case .signOut(reason: let r);
/// - with keepingStringLiterals, string text that spells a needle is a match.
struct SwiftSourceScan {
    struct Match {
        /// 1-based line of the match's first character.
        let line: Int
        /// The scanned text after the match, for a pin that reads what follows (a literal).
        let following: Substring
    }

    private let code: String
    private let scalars: [Unicode.Scalar]
    private let lineOfOffset: [Int]

    init(_ source: String, keepingStringLiterals keep: Bool = false) {
        var scanner = Scanner(source: Array(source.unicodeScalars), keep: keep)
        scanner.scanCode()
        scalars = scanner.out
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scanner.out)
        code = String(view)
        lineOfOffset = scanner.lines
    }

    func matches(of needle: String) -> [Match] {
        let wanted = Array(needle.unicodeScalars.filter { !$0.properties.isWhitespace })
        guard !wanted.isEmpty, scalars.count >= wanted.count else { return [] }
        var found: [Match] = []
        var offset = 0
        while offset <= scalars.count - wanted.count {
            if scalars[offset] == wanted[0], scalars[offset..<offset + wanted.count].elementsEqual(wanted) {
                let rest = code.unicodeScalars.index(code.unicodeScalars.startIndex, offsetBy: offset + wanted.count)
                found.append(Match(line: lineOfOffset[offset], following: code[rest...]))
                offset += wanted.count
            } else {
                offset += 1
            }
        }
        return found
    }

    func count(of needle: String) -> Int { matches(of: needle).count }

    /// Every .swift file under root, hidden ones included, with its text.
    static func swiftFiles(under root: URL) throws -> [(url: URL, text: String)] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }
        var files: [(url: URL, text: String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            files.append((url, try String(contentsOf: url, encoding: .utf8)))
        }
        return files
    }

    /// One pass over the scalars: code, a line comment, a nested block comment, a string literal (plain, multi-line,
    /// raw with any number of #, with interpolations scanned as code) or a regex literal (#/.../# with any number of #,
    /// or a bare /.../ on one line).
    private struct Scanner {
        let source: [Unicode.Scalar]
        let keep: Bool
        var out: [Unicode.Scalar] = []
        var lines: [Int] = []
        var index = 0
        var line = 1
        /// The last code scalar, and the identifier it ends, decide whether a / opens a bare regex literal.
        var last: Unicode.Scalar?
        var lastWord = ""
        var spaced = false

        init(source: [Unicode.Scalar], keep: Bool) {
            self.source = source
            self.keep = keep
        }

        private static let regexAfter = Set("([{,:;=!&|?+-*%<>^~".unicodeScalars)
        private static let regexAfterKeywords: Set<String> = ["return", "case", "in", "try", "await"]

        private func peek(_ ahead: Int = 0) -> Unicode.Scalar? {
            index + ahead < source.count ? source[index + ahead] : nil
        }

        private mutating func advance(_ count: Int = 1) {
            for _ in 0..<count where index < source.count {
                if source[index] == "\n" { line += 1 }
                index += 1
            }
        }

        private mutating func emit(_ scalar: Unicode.Scalar) {
            out.append(scalar)
            lines.append(line)
        }

        private static func isIdentifier(_ scalar: Unicode.Scalar) -> Bool {
            scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil
        }

        private mutating func emitCode(_ scalar: Unicode.Scalar) {
            emit(scalar)
            if Self.isIdentifier(scalar) {
                if spaced || last.map(Self.isIdentifier) != true { lastWord = "" }
                lastWord.unicodeScalars.append(scalar)
            } else {
                lastWord = ""
            }
            last = scalar
            spaced = false
        }

        /// A literal just ended: it is an operand, so a / after it divides.
        private mutating func endOperand() {
            last = "\""
            lastWord = ""
            spaced = false
        }

        /// Code to the end of the source or, inside an interpolation, through the ) that closes it.
        mutating func scanCode(interpolation: Bool = false) {
            var depth = 0
            while let scalar = peek() {
                if scalar == "/", peek(1) == "/" {
                    while let next = peek(), next != "\n" { advance() }
                } else if scalar == "/", peek(1) == "*" {
                    skipBlockComment()
                } else if let hashes = hashesBefore("\"") {
                    readString(hashes: hashes)
                } else if let hashes = hashesBefore("/"), hashes > 0 {
                    skipExtendedRegex(hashes: hashes)
                } else if scalar == "/", regexCanStart(), let length = bareRegexLength() {
                    advance(length)
                    endOperand()
                } else if scalar == "\u{60}" {
                    advance()
                } else if scalar.properties.isWhitespace {
                    spaced = true
                    advance()
                } else {
                    if interpolation, scalar == ")" {
                        if depth == 0 {
                            advance()
                            return
                        }
                        depth -= 1
                    } else if interpolation, scalar == "(" {
                        depth += 1
                    }
                    emitCode(scalar)
                    advance()
                }
            }
        }

        private mutating func skipBlockComment() {
            var depth = 0
            repeat {
                if peek() == "/", peek(1) == "*" {
                    depth += 1
                    advance(2)
                } else if peek() == "*", peek(1) == "/" {
                    depth -= 1
                    advance(2)
                } else {
                    advance()
                }
            } while depth > 0 && index < source.count
        }

        /// The number of # before the delimiter here, or nil when the delimiter does not follow (#if stays code).
        private func hashesBefore(_ delimiter: Unicode.Scalar) -> Int? {
            var hashes = 0
            while peek(hashes) == "#" { hashes += 1 }
            return peek(hashes) == delimiter ? hashes : nil
        }

        private func follows(_ delimiter: Unicode.Scalar, count: Int, then hashes: Int, at offset: Int = 0) -> Bool {
            for ahead in 0..<count where peek(offset + ahead) != delimiter { return false }
            for ahead in 0..<hashes where peek(offset + count + ahead) != "#" { return false }
            return true
        }

        private mutating func readString(hashes: Int) {
            advance(hashes)
            let quotes = follows("\"", count: 3, then: 0) ? 3 : 1
            advance(quotes)
            emit("\"")
            while index < source.count {
                if follows("\"", count: quotes, then: hashes) {
                    advance(quotes + hashes)
                    break
                }
                if source[index] == "\\", follows("#", count: hashes, then: 0, at: 1) {
                    if peek(1 + hashes) == "(" {
                        advance(hashes + 2)
                        emit("\\")
                        emit("(")
                        scanCode(interpolation: true)
                        emit(")")
                    } else {
                        for _ in 0..<(hashes + 2) where index < source.count {
                            if keep { emit(source[index]) }
                            advance()
                        }
                    }
                    continue
                }
                if keep { emit(source[index]) }
                advance()
            }
            emit("\"")
            endOperand()
        }

        private mutating func skipExtendedRegex(hashes: Int) {
            advance(hashes + 1)
            while index < source.count, !follows("/", count: 1, then: hashes) { advance() }
            advance(hashes + 1)
            endOperand()
        }

        /// A / opens a bare regex when it cannot be an infix operator: nothing before it, or an operator, an opening
        /// bracket, a separator or a keyword that expects an operand; and the next scalar is not whitespace, / or *.
        private func regexCanStart() -> Bool {
            guard let next = peek(1), !next.properties.isWhitespace, next != "/", next != "*" else { return false }
            guard let last else { return true }
            return Self.regexAfter.contains(last) || Self.regexAfterKeywords.contains(lastWord)
        }

        /// The length through the closing /, when it closes on this line. As in SE-0354, an unbalanced ) or a space or
        /// tab before the closing / means no regex, so the / in reduce(1, /) stays an operator.
        private func bareRegexLength() -> Int? {
            var ahead = 1
            var depth = 0
            while let scalar = peek(ahead), scalar != "\n" {
                if scalar == "\\" {
                    ahead += 2
                    continue
                }
                if scalar == "/" {
                    return peek(ahead - 1) == " " || peek(ahead - 1) == "\t" ? nil : ahead + 1
                }
                if scalar == "(" { depth += 1 }
                if scalar == ")" {
                    if depth == 0 { return nil }
                    depth -= 1
                }
                ahead += 1
            }
            return nil
        }
    }
}
