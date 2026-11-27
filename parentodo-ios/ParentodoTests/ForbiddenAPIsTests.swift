import Foundation
import Testing

/// Structural invariant tests asserting that forbidden APIs never re-enter the source tree.
///
/// Why a grep-based test: App Store "Required Reasons API" review auto-rejects apps whose
/// `PrivacyInfo.xcprivacy` omits categories for APIs the binary actually links (e.g.
/// `NSPrivacyAccessedAPICategoryPasteboard`). The safest long-term contract is *not* to
/// declare the category but to guarantee the binary never references the API. A structural
/// test catches accidental reintroduction immediately.
@Suite("Forbidden APIs")
struct ForbiddenAPIsTests {

    @Test("UIPasteboard must not appear anywhere in Sources/ (Issue #50)")
    func noPasteboardReferencesInSources() throws {
        let sourcesRoot = try Self.sourcesRoot()
        let matches = try Self.grepSwift(pattern: "UIPasteboard", under: sourcesRoot)

        let formatted = matches
            .map { "\($0.path.relative(to: sourcesRoot)):\($0.line): \($0.text)" }
            .joined(separator: "\n")

        #expect(
            matches.isEmpty,
            """
            Forbidden API 'UIPasteboard' referenced in Sources/. Pasteboard access triggers \
            App Store Required-Reasons-API rejection unless declared in PrivacyInfo.xcprivacy. \
            Project policy: do not use UIPasteboard — rely on Universal Links / custom scheme \
            for invite tokens instead. Offending references:
            \(formatted)
            """
        )
    }

    @Test("UI tests must query app elements by accessibility identifier")
    func uiTestsUseAccessibilityIdentifiersForAppElements() throws {
        let uiTestsRoot = try Self.uiTestsRoot()
        let matches = try Self.literalAppElementQueries(under: uiTestsRoot)
            .filter { !Self.looksLikeAccessibilityIdentifier($0.literal) }

        let formatted = matches
            .map { "\($0.path.relative(to: uiTestsRoot)):\($0.line): \(Self.selectorPrefixDisplay($0.selectorPrefix))\"\($0.literal)\"]" }
            .joined(separator: "\n")

        #expect(
            matches.isEmpty,
            """
            UI tests must not locate app elements by visible copy. Visible labels are localized \
            and may change; app code must expose stable accessibility identifiers instead. Replace \
            these queries with stable kebab-case accessibility identifiers, or fix the app view \
            to expose one:
            \(formatted)
            """
        )
    }

    @Test(
        "Classifier accepts stable identifiers and rejects visible copy",
        arguments: zip(
            [
                "todo-row-custom-id",
                "tab-home",
                "contents-guide-child-\\(guide.memberId)",
                "6 todos\nwere added.",
                "Hello \\(name)",
                "todo \\(count) items",
                "\\(name)",
                "",
                "parentodo-child-\\(name",
                "Todo-Row-\\(id)",
                "todo-row-\\( )"
            ],
            [
                true, true, true,
                false, false, false, false, false, false, false, false
            ]
        )
    )
    func identifierClassifier(literal: String, accepted: Bool) {
        #expect(
            Self.looksLikeAccessibilityIdentifier(literal) == accepted,
            "literal '\(literal)' must be classed as \(accepted ? "stable" : "visible copy")"
        )
    }

    @Test("A query split over lines is still checked, and one in a comment is not")
    func appElementQueriesAreReadInTheCode() {
        let path = URL(fileURLWithPath: "/Fixture.swift")
        let split = Self.appElementQueries(
            in: Self.kept("let b = app.buttons[\n    \"Save\"]\n"), path: path, prefixes: ["app.buttons[\""]
        )
        #expect(split.map(\.literal) == ["Save"])
        #expect(split.map(\.line) == [1])
        let quiet = Self.appElementQueries(
            in: Self.kept("// app.buttons[\"Save\"]\n"), path: path, prefixes: ["app.buttons[\""]
        )
        #expect(quiet.isEmpty)
    }

    // MARK: - Helpers

    /// Walks up from this test file to locate `parentodo-ios/Parentodo/Sources/`.
    private static func sourcesRoot(from testFile: String = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: testFile).deletingLastPathComponent()
        // parentodo-ios/ParentodoTests/ → parentodo-ios/ → Parentodo/Sources
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("Parentodo").appendingPathComponent("Sources")
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
            dir = dir.deletingLastPathComponent()
            if dir.path == "/" { break }
        }
        throw StructuralTestError.sourcesRootNotFound(fromTestFile: testFile)
    }

    /// Walks up from this test file to locate `parentodo-ios/ParentodoUITests/`.
    private static func uiTestsRoot(from testFile: String = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: testFile).deletingLastPathComponent()
        for _ in 0..<6 {
            let candidate = dir.appendingPathComponent("ParentodoUITests")
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
            dir = dir.deletingLastPathComponent()
            if dir.path == "/" { break }
        }
        throw StructuralTestError.uiTestsRootNotFound(fromTestFile: testFile)
    }

    private struct Match {
        let path: URL
        let line: Int
        let text: String
    }

    private struct AppElementQueryMatch {
        let path: URL
        let line: Int
        let selectorPrefix: String
        let literal: String
    }

    private static func grepSwift(pattern: String, under root: URL) throws -> [Match] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [Match] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let contents = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in contents.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if line.contains(pattern) {
                    results.append(Match(path: url, line: index + 1, text: String(line).trimmingCharacters(in: .whitespaces)))
                }
            }
        }
        return results
    }

    private static func literalAppElementQueries(under root: URL) throws -> [AppElementQueryMatch] {
        let selectorPrefixes = [
            "app.buttons[\"",
            "app.cells[\"",
            "app.collectionViews[\"",
            "app.images[\"",
            "app.otherElements[\"",
            "app.pickers[\"",
            "app.scrollViews[\"",
            "app.secureTextFields[\"",
            "app.segmentedControls[\"",
            "app.staticTexts[\"",
            "app.switches[\"",
            "app.tables[\"",
            "app.tabBars.buttons[\"",
            "app.textFields[\"",
            "app.textViews[\""
        ]

        var results: [AppElementQueryMatch] = []
        for file in try SwiftSourceScan.swiftFiles(under: root, keepingStringLiterals: true) {
            results += appElementQueries(in: file.scan, path: file.url, prefixes: selectorPrefixes)
        }
        return results
    }

    /// Each literal app element query, read in the code with string literals kept (SwiftSourceScan), so a query split
    /// over lines is still checked and one in a comment is not.
    private static func appElementQueries(
        in scan: SwiftSourceScan, path: URL, prefixes: [String]
    ) -> [AppElementQueryMatch] {
        prefixes.flatMap { prefix in
            scan.matches(of: prefix).compactMap { match -> AppElementQueryMatch? in
                guard let end = match.following.firstIndex(of: "\"") else { return nil }
                return AppElementQueryMatch(
                    path: path, line: match.line, selectorPrefix: prefix, literal: String(match.following[..<end])
                )
            }
        }
    }

    private static func kept(_ text: String) -> SwiftSourceScan { SwiftSourceScan(text, keepingStringLiterals: true) }

    /// A stable identifier is lower-case kebab/snake text, optionally with Swift
    /// interpolation between those static segments. Interpolation at the start,
    /// unbalanced interpolation, or any uppercase, space or punctuation in a
    /// static segment marks the literal as visible copy.
    private static func looksLikeAccessibilityIdentifier(_ literal: String) -> Bool {
        guard !literal.isEmpty else { return false }
        var staticSegments: [String] = []
        var segment = ""
        var index = literal.startIndex
        while index < literal.endIndex {
            let next = literal.index(after: index)
            if literal[index] == "\\", next < literal.endIndex, literal[next] == "(" {
                staticSegments.append(segment)
                segment = ""
                var depth = 1
                var expression = ""
                var cursor = literal.index(index, offsetBy: 2)
                while cursor < literal.endIndex, depth > 0 {
                    let char = literal[cursor]
                    if char == "(" {
                        depth += 1
                    } else if char == ")" {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    if depth > 0 { expression.append(char) }
                    cursor = literal.index(after: cursor)
                }
                guard depth == 0, !expression.trimmingCharacters(in: .whitespaces).isEmpty else {
                    return false
                }
                index = literal.index(after: cursor)
                continue
            }
            segment.append(literal[index])
            index = next
        }
        staticSegments.append(segment)
        guard staticSegments[0].first?.isLowercase == true else { return false }
        return staticSegments.allSatisfy { part in
            part.allSatisfy { char in
                char.isLowercase || char.isNumber || char == "-" || char == "_" || char == "."
            }
        }
    }

    private static func selectorPrefixDisplay(_ prefix: String) -> String {
        String(prefix.dropLast())
    }

    private enum StructuralTestError: Error, CustomStringConvertible {
        case sourcesRootNotFound(fromTestFile: String)
        case uiTestsRootNotFound(fromTestFile: String)

        var description: String {
            switch self {
            case .sourcesRootNotFound(let testFile):
                return "Could not locate Parentodo/Sources/ starting from \(testFile)"
            case .uiTestsRootNotFound(let testFile):
                return "Could not locate ParentodoUITests/ starting from \(testFile)"
            }
        }
    }
}

private extension URL {
    func relative(to base: URL) -> String {
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        return self.path.hasPrefix(basePath) ? String(self.path.dropFirst(basePath.count)) : self.path
    }
}
