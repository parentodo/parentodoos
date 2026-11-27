import Foundation

/// Swift source as the source-scan pins read it: comments removed, string and regex literal contents removed (string
/// text kept, with keepingStringLiterals, for a pin that reads a literal), and whitespace outside literals dropped. A
/// backticked name is one identifier and keeps only its letters, digits and _, so `signOut` reads as signOut and a //,
/// a quote or a #/ inside a name opens nothing. The code inside a string interpolation, \( ... ), is scanned as code,
/// and a compiler directive (#if, #elseif, #else, #endif) with the rest of its line is not code, so a call split around
/// #if DEBUG ... #else ... #endif counts. A needle is matched with its own whitespace dropped too, so a call split over
/// lines counts once, two calls on one line count twice, and a call in a comment or inside a string literal does not
/// count. Counting by line misses the first and miscounts the second (review train4-r3 of SignOutCallSiteTests). The
/// scan reads unicode scalars and ends a line at \n, \r\n or a lone \r, so a CRLF or CR file scans like an LF one and a
/// combining mark after a quote leaves the quote a quote.
///
/// A / outside a literal or a comment is an operator. Only the compiler can tell a bare /.../ regex literal from
/// division, and two scanners that guessed both read real calls wrong. So the scan does not guess: where a bare regex
/// could open, at a line start, after whitespace or not after an operand, with another / later on its line, it
/// reports a diagnostic whatever the regex would hold, and swiftFiles(under:) and readSwift(at:) refuse the
/// file. A pin that reads an unreadable file fails; it never reads green. Each file is scanned once: both return the
/// scan.
///
/// Known limits, which need a parser (the per-line rule missed them too):
/// - a method reference is not a match: let f = session.signOut, then try await f(.x);
/// - a call through a metatype value is not a match: let F = Firestore.self, then F.firestore();
/// - an enum case pattern that spells a needle is a match: case .signOut(reason: let r);
/// - with keepingStringLiterals, string text that spells a needle is a match;
/// - a comment between two names joins them, so sign/**/Out is a match (it does not compile, so it only adds a match).
struct SwiftSourceScan {
    struct Match {
        /// 1-based line of the match's first character.
        let line: Int
        /// The scanned text after the match, for a pin that reads what follows (a literal).
        let following: Substring
    }

    /// A place the scan cannot read with certainty, at the 1-based line where it starts.
    struct Diagnostic: Equatable, CustomStringConvertible {
        enum Problem: Equatable {
            case ambiguousSlash, openString, openComment, openRegex, openInterpolation, openRawIdentifier
            case textAfterMultilineOpener
        }

        let line: Int
        let problem: Problem

        var description: String {
            switch problem {
            case .ambiguousSlash: "this / could open a bare regex literal the scan cannot read"
            case .openString: "this string literal does not close"
            case .openComment: "this block comment does not close"
            case .openRegex: "this #/.../# regex literal does not close"
            case .openInterpolation: "this interpolation does not close"
            case .openRawIdentifier: "this backticked name does not close on its line"
            case .textAfterMultilineOpener: "text follows this \"\"\" on its line, which swiftc rejects"
            }
        }
    }

    /// A file a pin read has a place the scan cannot read, so the pin fails instead of counting a guess.
    struct UnreadableSource: Error, CustomStringConvertible {
        let places: [String]

        var description: String {
            "The source scan cannot read \(places.joined(separator: "; ")). A bare /.../ regex literal is the usual "
                + "cause: write it as #/.../# or Regex(...)."
        }
    }

    let diagnostics: [Diagnostic]
    /// Where each string and #/.../# regex literal is, as offsets into the source's unicode scalars, for the swiftc
    /// check that each one is a whole literal (scripts/verify/swift-source-scan-literals.test.js).
    let literals: [Range<Int>]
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
        diagnostics = scanner.diagnostics
        literals = scanner.literals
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

    /// The scan of a .swift file a pin reads. Throws UnreadableSource when the scan has a diagnostic in it.
    static func readSwift(at url: URL, keepingStringLiterals keep: Bool = false) throws -> SwiftSourceScan {
        try checked([url], keep: keep)[0].scan
    }

    /// The scan of every .swift file under root, hidden ones included. Throws UnreadableSource, naming every place, when
    /// the scan has a diagnostic in any of them.
    static func swiftFiles(
        under root: URL, keepingStringLiterals keep: Bool = false
    ) throws -> [(url: URL, scan: SwiftSourceScan)] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }
        let urls = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        return try checked(urls, keep: keep)
    }

    private static func checked(_ urls: [URL], keep: Bool) throws -> [(url: URL, scan: SwiftSourceScan)] {
        let files = try urls.map { url in
            (url: url, scan: SwiftSourceScan(try String(contentsOf: url, encoding: .utf8), keepingStringLiterals: keep))
        }
        let places = files.flatMap { file in file.scan.diagnostics.map { "\(file.url.path):\($0.line) (\($0))" } }
        guard places.isEmpty else { throw UnreadableSource(places: places) }
        return files
    }

    /// One pass over the scalars: code, a line comment, a nested block comment, a string literal (plain, multi-line,
    /// raw with any number of #, with interpolations scanned as code) or a #/.../# regex literal (any number of #).
    private struct Scanner {
        let source: [Unicode.Scalar]
        let keep: Bool
        var out: [Unicode.Scalar] = []
        var lines: [Int] = []
        var diagnostics: [Diagnostic] = []
        var literals: [Range<Int>] = []
        var index = 0
        var line = 1
        /// What came before a /: after an operand (a name that is not a keyword, a member name, a ) or ], or a postfix
        /// ! or ? after one) it divides; at a line start, after whitespace, an operator, a bracket, a separator or a
        /// keyword it could open a bare regex.
        var atLineStart = true
        var spaced = false
        var afterOperand = false
        var word = ""
        var inWord = false
        /// How many . were emitted just before this scalar, with nothing between: a name after exactly one is a member.
        var dots = 0

        init(source: [Unicode.Scalar], keep: Bool) {
            self.source = source
            self.keep = keep
        }

        private static let keywords: Set<String> = [
            "any", "as", "await", "break", "case", "catch", "consume", "continue", "copy", "default", "defer",
            "discard", "do", "each", "else", "fallthrough", "for", "func", "guard", "if", "import", "in", "inout", "is",
            "let", "operator", "repeat", "return", "some", "switch", "then", "throw", "throws", "try", "var", "where",
            "unsafe", "while", "yield"
        ]

        private func peek(_ ahead: Int = 0) -> Unicode.Scalar? {
            index + ahead < source.count ? source[index + ahead] : nil
        }

        private static func isLineEnd(_ scalar: Unicode.Scalar?) -> Bool { scalar == "\n" || scalar == "\r" }

        private mutating func advance(_ count: Int = 1) {
            for _ in 0..<count where index < source.count {
                if source[index] == "\n" || (source[index] == "\r" && peek(1) != "\n") {
                    line += 1
                    atLineStart = true
                }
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
                if !inWord { word = dots == 1 ? "." : "" }
                word.unicodeScalars.append(scalar)
                inWord = true
                afterOperand = word.hasPrefix(".") || !Self.keywords.contains(word)
            } else {
                let postfix = (scalar == "!" || scalar == "?") && afterOperand && !spaced
                word = ""
                inWord = false
                afterOperand = scalar == ")" || scalar == "]" || postfix
            }
            dots = scalar == "." ? dots + 1 : 0
            atLineStart = false
            spaced = false
        }

        /// A literal or a backticked name just ended: it is an operand, so a / after it divides.
        private mutating func endOperand() {
            word = ""
            inWord = false
            dots = 0
            afterOperand = true
            atLineStart = false
            spaced = false
        }

        /// Code to the end of the source or, inside an interpolation, through the ) that closes it.
        mutating func scanCode(interpolation: Bool = false) {
            let opened = line
            var depth = 0
            while let scalar = peek() {
                if scalar == "/", peek(1) == "/" {
                    while index < source.count, !Self.isLineEnd(peek()) { advance() }
                } else if scalar == "/", peek(1) == "*" {
                    skipBlockComment()
                } else if let hashes = hashesBefore("\"") {
                    readString(hashes: hashes)
                } else if let hashes = hashesBefore("/"), hashes > 0 {
                    skipExtendedRegex(hashes: hashes)
                } else if scalar == "\u{60}" {
                    readRawIdentifier()
                } else if atDirective() {
                    skipDirective()
                } else if scalar.properties.isWhitespace {
                    inWord = false
                    dots = 0
                    spaced = true
                    advance()
                } else {
                    if scalar == "/", couldOpenRegex() {
                        diagnostics.append(Diagnostic(line: line, problem: .ambiguousSlash))
                    }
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
            if interpolation { diagnostics.append(Diagnostic(line: opened, problem: .openInterpolation)) }
        }

        /// Whether the / here, read as an operator, might open a bare regex literal: it is at a line start, after
        /// whitespace or not after an operand, the next scalar is not a space or a ), and another / follows on this
        /// line. What the regex would hold does not matter: a body that spells a needle adds a match, and one with a
        /// quote or a comment opener hides one. A backslash protects nothing here.
        private func couldOpenRegex() -> Bool {
            guard atLineStart || spaced || !afterOperand,
                  let next = peek(1), next != " ", next != ")" else { return false }
            var ahead = 1
            while let scalar = peek(ahead), !Self.isLineEnd(scalar) {
                if scalar == "/" { return true }
                ahead += 1
            }
            return false
        }

        /// A backticked name, which cannot span lines: one identifier, of which only the letters, digits and _ are
        /// emitted. It is an operand, so a / after it divides, even after `return`.
        private mutating func readRawIdentifier() {
            let opened = line
            advance()
            while let scalar = peek(), scalar != "\u{60}", !Self.isLineEnd(scalar) {
                if Self.isIdentifier(scalar) { emit(scalar) }
                advance()
            }
            if peek() == "\u{60}" {
                advance()
            } else {
                diagnostics.append(Diagnostic(line: opened, problem: .openRawIdentifier))
            }
            endOperand()
        }

        /// A comment separates what is around it as whitespace does, so x/**/in reads as x in.
        private mutating func skipBlockComment() {
            let opened = line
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
            if depth > 0 { diagnostics.append(Diagnostic(line: opened, problem: .openComment)) }
            inWord = false
            dots = 0
            spaced = true
        }

        /// Whether a compiler directive (#if, #elseif, #else or #endif, a whole name) starts here, at a line start.
        private func atDirective() -> Bool {
            guard atLineStart, peek() == "#" else { return false }
            var name = ""
            var ahead = 1
            while let scalar = peek(ahead), Self.isIdentifier(scalar) {
                name.unicodeScalars.append(scalar)
                ahead += 1
            }
            return ["if", "elseif", "else", "endif"].contains(name)
        }

        /// A directive and its condition are not code, so Firestore, #if DEBUG, .firestore() reads as one call. The
        /// skip ends before the line end or a comment opener, so a comment after the condition is still a comment.
        private mutating func skipDirective() {
            while let scalar = peek(), !Self.isLineEnd(scalar) {
                if scalar == "/", peek(1) == "/" || peek(1) == "*" { return }
                advance()
            }
        }

        /// The number of # before the delimiter here, or nil when the delimiter does not follow (#if opens nothing).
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

        /// A string literal. A one-line literal that reaches a line end does not close; it is reported and ends there.
        /// As swiftc reads it, """ opens a multi-line literal only when a line end follows it at once. Otherwise a raw
        /// literal is one line whose text starts with quotes (#"""# holds one quote), and a plain one is reported.
        private mutating func readString(hashes: Int) {
            let opened = line
            let start = index
            advance(hashes)
            let lineEndAfter = Self.isLineEnd(peek(3))
            let multiline = follows("\"", count: 3, then: 0) && (lineEndAfter || hashes == 0)
            if multiline, !lineEndAfter { diagnostics.append(Diagnostic(line: line, problem: .textAfterMultilineOpener)) }
            let quotes = multiline ? 3 : 1
            advance(quotes)
            emit("\"")
            var closed = false
            while index < source.count {
                if follows("\"", count: quotes, then: hashes) {
                    advance(quotes + hashes)
                    closed = true
                    break
                }
                if quotes == 1, Self.isLineEnd(peek()) { break }
                if source[index] == "\\", follows("#", count: hashes, then: 0, at: 1) {
                    if peek(1 + hashes) == "(" {
                        advance(hashes + 2)
                        emit("\\")
                        // \( opens an expression as ( does, so a / right after it could open a bare regex.
                        emitCode("(")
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
            if !closed { diagnostics.append(Diagnostic(line: opened, problem: .openString)) }
            literals.append(start..<index)
            emit("\"")
            endOperand()
        }

        /// A #/.../# regex literal, which may span lines. A backslash escapes the scalar after it, so \/# does not close.
        private mutating func skipExtendedRegex(hashes: Int) {
            let opened = line
            let start = index
            advance(hashes + 1)
            var closed = false
            while index < source.count {
                if peek() == "\\" {
                    advance(2)
                } else if follows("/", count: 1, then: hashes) {
                    advance(hashes + 1)
                    closed = true
                    break
                } else {
                    advance()
                }
            }
            if !closed { diagnostics.append(Diagnostic(line: opened, problem: .openRegex)) }
            literals.append(start..<index)
            endOperand()
        }
    }
}
